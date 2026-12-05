#!/usr/bin/env python3
"""Offline unit tests for py/tg_center_bot.py security, parsing, and atomic config handling."""
import io
import json
import os
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "py"))


class DummyHandler:
    def __init__(self, headers=None, body=b""):
        self.headers = headers or {}
        self.rfile = io.BytesIO(body)


class TestTgCenterBot(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.cfg_path = os.path.join(self.tmp.name, "telegram.json")
        self.lock_path = os.path.join(self.tmp.name, "manager.lock")
        os.environ["SB_LOCK_FILE"] = self.lock_path
        import tg_center_bot as bot
        self.bot = bot
        self.bot.CONFIG_PATH = self.cfg_path
        self.bot.LOCK_PATH = self.lock_path

    def tearDown(self):
        self.tmp.cleanup()

    def test_authorized_constant_time(self):
        self.bot.save_config({"access_secret": "s3cr3t-token"})
        self.assertTrue(self.bot.authorized(DummyHandler({"X-SB-TG-Secret": "s3cr3t-token"})))
        self.assertFalse(self.bot.authorized(DummyHandler({"X-SB-TG-Secret": "wrong"})))
        self.assertFalse(self.bot.authorized(DummyHandler({})))

    def test_read_json_limits_and_validation(self):
        h_ok = DummyHandler({"Content-Length": "13"}, b'{"hello":"v"}')
        self.assertEqual(self.bot.read_json(h_ok), {"hello": "v"})

        h_neg = DummyHandler({"Content-Length": "-1"}, b"")
        with self.assertRaises(ValueError):
            self.bot.read_json(h_neg)

        h_big = DummyHandler({"Content-Length": str(self.bot.MAX_REQUEST_BYTES + 1)}, b"{}")
        with self.assertRaises(self.bot.PayloadTooLargeError):
            self.bot.read_json(h_big)

        h_list = DummyHandler({"Content-Length": "2"}, b"[]")
        with self.assertRaises(ValueError):
            self.bot.read_json(h_list)

    def test_corrupt_config_creates_backup(self):
        with open(self.cfg_path, "w", encoding="utf-8") as f:
            f.write("{broken json")
        loaded = self.bot.load_config()
        self.assertEqual(loaded, {})
        backups = [p for p in os.listdir(self.tmp.name) if p.startswith("telegram.json.corrupt.")]
        self.assertEqual(len(backups), 1)

    def test_atomic_save_and_reload(self):
        payload = {"enabled": True, "access_secret": "abc", "reports": {"n1": {"vps_name": "HK"}}}
        self.bot.save_config(payload)
        self.assertEqual(self.bot.load_config(), payload)
        with open(self.cfg_path, "r", encoding="utf-8") as f:
            self.assertEqual(json.load(f), payload)

    def test_parse_expire_input_padding(self):
        self.assertEqual(self.bot.parse_expire_input("0"), "0")
        self.assertEqual(self.bot.parse_expire_input("2026-12-5"), "2026-12-05")
        self.assertEqual(self.bot.parse_expire_input("2026/6/5"), "2026-06-05")
        self.assertIsNone(self.bot.parse_expire_input("2026-02-30"))

    def test_admin_alerts_and_per_vps_offline_mute(self):
        sent = []
        orig_send = self.bot.send_message
        self.bot.send_message = lambda cid, text, keyboard=None: (sent.append((cid, text)), {"ok": True})[1]
        try:
            cfg = {
                "admin_chat_ids": ["1001"],
                "reports": {
                    "v1": {"vps_id": "v1", "vps_name": "主力香港", "received_at": 1000},
                    "v2": {"vps_id": "v2", "vps_name": "抢占日本", "received_at": 1000},
                },
                "vps_settings": {"v2": {"offline_notify": False}},
                "notify_state": {},
            }
            self.bot.save_config(cfg)
            # 超过 15 分钟失联：v1 报警，v2 已单机静音不报
            count = self.bot.check_offline_nodes_once(now=3000)
            self.assertEqual(count, 1)
            self.assertEqual(len(sent), 1)
            self.assertIn("主力香港", sent[0][1])
            # 重复巡检不刷屏
            self.assertEqual(self.bot.check_offline_nodes_once(now=3100), 0)
            # v1 恢复上报：触发恢复通知 + 用户超流量停用提醒
            cfg_now = self.bot.load_config()
            report_v1 = {
                "vps_id": "v1",
                "vps_name": "主力香港",
                "users": [
                    {"username": "hann", "enabled": False, "disabled_reason": "quota_exceeded", "quota_gb": 10, "used_up_bytes": 11 * 1024**3, "used_down_bytes": 0, "manual_added_bytes": 0, "last_reset_period": "2026-12", "expire_at": "0"}
                ],
            }
            self.bot.evaluate_reminders(cfg_now, report_v1)
            self.assertTrue(any("恢复在线" in t and "主力香港" in t for _, t in sent))
            self.assertTrue(any("超流量停用" in t and "hann" in t for _, t in sent))
        finally:
            self.bot.send_message = orig_send

    def test_vps_event_wakeup(self):
        ev = self.bot.get_vps_event("v-wake")
        ev.clear()
        self.assertFalse(ev.is_set())
        self.bot.notify_vps_task("v-wake")
        self.assertTrue(ev.is_set())

    def test_extract_bind_token_from_link_or_start(self):
        self.assertEqual(self.bot.extract_bind_token_from_text("/start bind_abc123"), "abc123")
        self.assertEqual(
            self.bot.extract_bind_token_from_text("https://t.me/my_sb_bot?start=bind_xyz_789"),
            "xyz_789",
        )
        self.assertEqual(self.bot.extract_bind_token_from_text("bind_raw01"), "raw01")
        self.assertIsNone(self.bot.extract_bind_token_from_text("/start"))
        self.assertIsNone(self.bot.extract_bind_token_from_text("hello"))

    def test_remove_offline_vps_and_unbound_text(self):
        rendered = []
        orig_render = self.bot.render_page
        self.bot.render_page = lambda cid, text, kb=None, mid=None: rendered.append((text, kb))
        try:
            self.bot.render_unbound_user_state(123)
            self.assertIn("生成绑定链接后发送到此", rendered[-1][0])

            cfg = {
                "reports": {"dead1": {"vps_id": "dead1", "vps_name": "旧测试机", "received_at": 100, "users": []}},
                "vps_settings": {"dead1": {"offline_notify": False}},
                "notify_state": {"admin:offline:dead1": 2000},
            }
            self.bot.save_config(cfg)
            self.assertTrue(self.bot.is_report_offline(cfg["reports"]["dead1"], now=3000))
            self.bot.do_remove_vps(123, "dead1")
            after = self.bot.load_config()
            self.assertNotIn("dead1", after.get("reports") or {})
            self.assertNotIn("dead1", after.get("vps_settings") or {})
            self.assertNotIn("admin:offline:dead1", after.get("notify_state") or {})
        finally:
            self.bot.render_page = orig_render

    def test_h12_h13_e01_e07_fixes(self):
        # H12: 同名新用户 uid 不同不串号
        cfg = {
            "reports": {
                "v1": {
                    "vps_id": "v1",
                    "vps_name": "HK",
                    "users": [
                        {"username": "bob", "uid": "uid_bob"},
                        {"username": "alice", "uid": "uid_new"},
                    ],
                }
            }
        }
        _, found_mismatch = self.bot.find_report_user(cfg, {"vps_id": "v1", "username": "alice", "account_uid": "uid_old"})
        self.assertIsNone(found_mismatch)
        _, found_match = self.bot.find_report_user(cfg, {"vps_id": "v1", "username": "alice", "account_uid": "uid_new"})
        self.assertIsNotNone(found_match)

        # H13: 按真实用户名寻址，不受前面增删行影响
        _, u = self.bot.find_report_user_by_index(cfg, "v1", "alice")
        self.assertEqual(u["uid"], "uid_new")

        # E01: 发送失败时不写入 notify_state
        orig_send = self.bot.send_message
        self.bot.send_message = lambda cid, text, keyboard=None: {"ok": False}
        try:
            self.bot.save_config({"notify_state": {}})
            sent_n = self.bot.dispatch_pending_alerts([("1001", "hello", "k:fail")])
            self.assertEqual(sent_n, 0)
            self.assertNotIn("k:fail", (self.bot.load_config().get("notify_state") or {}))
        finally:
            self.bot.send_message = orig_send

        # E07: 多机解绑其中一台后展示剩余列表，不误报“当前没有绑定”
        rendered = []
        orig_render = self.bot.render_page
        self.bot.render_page = lambda cid, text, kb=None, mid=None: rendered.append((text, kb))
        try:
            self.bot.save_config({
                "bindings": [
                    {"tg_user_id": 77, "chat_id": 77, "vps_id": "v1", "vps_name": "HK", "username": "u1", "active": True},
                    {"tg_user_id": 77, "chat_id": 77, "vps_id": "v2", "vps_name": "JP", "username": "u2", "active": True},
                ]
            })
            self.bot.do_unbind(77, 77, 0)
            self.assertNotIn("当前没有绑定", rendered[-1][0])
        finally:
            self.bot.render_page = orig_render


if __name__ == "__main__":
    suite = unittest.defaultTestLoader.loadTestsFromTestCase(TestTgCenterBot)
    res = unittest.TextTestRunner(verbosity=0).run(suite)
    if not res.wasSuccessful():
        sys.exit(1)
    print("PASS py/tg_center_bot.py unit tests (auth, payload bounds, corrupt backup, atomic save)")
