#!/usr/bin/env python3
"""py/sub_server.py：流量/到期响应头、随机码查找、真实 HTTP 往返。"""
import base64, http.client, importlib.util, json, pathlib, socket, subprocess, sys, tempfile, time, unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("sub_server", ROOT / "py" / "sub_server.py")
sub = importlib.util.module_from_spec(spec); spec.loader.exec_module(sub)
TOKEN = "A" * 31 + "b"


class HeaderTests(unittest.TestCase):
    def test_quota_and_expiry(self):
        h = sub.userinfo_header({"used_up_bytes": 100, "used_down_bytes": 900, "quota_gb": 2, "expire_at": "2027-01-05"})
        # 2027-01-05 00:00 东八区 = 2027-01-04 16:00 UTC
        self.assertEqual(h, "upload=100; download=900; total=2147483648; expire=1799078400")

    def test_unlimited_and_permanent_omit_fields(self):
        self.assertEqual(sub.userinfo_header({"used_up_bytes": 5, "used_down_bytes": 7, "quota_gb": 0, "expire_at": "0"}),
                         "upload=5; download=7")

    def test_manual_correction_never_negative(self):
        self.assertEqual(sub.userinfo_header({"used_up_bytes": 50, "used_down_bytes": 10, "manual_added_bytes": -100}),
                         "upload=0; download=0")
        self.assertEqual(sub.userinfo_header({"used_up_bytes": 50, "used_down_bytes": 10, "manual_added_bytes": 40}),
                         "upload=50; download=50")

    def test_lookup_rejects_unknown_deleted_and_reused_name(self):
        index = {"tokens": {TOKEN: {"user": "hann", "uid": "u1", "body": "eA=="}}}
        users = {"users": {"hann": {"uid": "u1"}}}
        self.assertEqual(sub.lookup(index, users, TOKEN)[0], "eA==")
        self.assertIsNone(sub.lookup(index, users, "B" * 32))
        self.assertIsNone(sub.lookup(index, {"users": {}}, TOKEN))
        self.assertIsNone(sub.lookup(index, {"users": {"hann": {"uid": "u2"}}}, TOKEN))


class HttpTests(unittest.TestCase):
    def test_real_server(self):
        with tempfile.TemporaryDirectory() as d:
            d = pathlib.Path(d)
            s = socket.socket(); s.bind(("127.0.0.1", 0)); port = s.getsockname()[1]; s.close()
            body = base64.b64encode(b"anytls://p@1.2.3.4:443").decode()
            (d / "server.json").write_text(json.dumps({"port": port}))
            (d / "index.json").write_text(json.dumps({"tokens": {TOKEN: {"user": "admin", "uid": "", "body": body}}}))
            (d / "db.json").write_text(json.dumps({"users": {"admin": {"used_up_bytes": 1, "used_down_bytes": 2}}}))
            p = subprocess.Popen([sys.executable, str(ROOT / "py" / "sub_server.py"), str(d), str(d / "db.json")])
            try:
                for _ in range(50):
                    try:
                        socket.create_connection(("127.0.0.1", port), timeout=0.2).close(); break
                    except OSError:
                        time.sleep(0.1)
                c = http.client.HTTPConnection("127.0.0.1", port, timeout=3)
                c.request("GET", "/" + TOKEN); r = c.getresponse()
                self.assertEqual(r.status, 200)
                self.assertEqual(r.read().decode(), body)
                self.assertEqual(r.getheader("subscription-userinfo"), "upload=1; download=2")
                # 用户库更新后无需重启即生效
                time.sleep(0.05)
                (d / "db.json").write_text(json.dumps({"users": {"admin": {"used_up_bytes": 10, "used_down_bytes": 20, "quota_gb": 1}}}))
                c.request("GET", "/" + TOKEN); r = c.getresponse(); r.read()
                self.assertEqual(r.getheader("subscription-userinfo"), "upload=10; download=20; total=1073741824")
                for bad in ["/" + "B" * 32, "/", "/../index.json", "/" + TOKEN + "/x"]:
                    c.request("GET", bad); r = c.getresponse(); r.read()
                    self.assertEqual(r.status, 404, bad)
            finally:
                p.terminate(); p.wait(timeout=5)


if __name__ == "__main__":
    outcome = unittest.main(verbosity=1, exit=False)
    if not outcome.result.wasSuccessful():
        sys.exit(1)
    print("PASS py/sub_server.py unit tests (userinfo header, lookup, real HTTP)")
