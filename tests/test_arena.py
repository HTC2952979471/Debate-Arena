import io
import json
import sys
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch
from urllib.error import HTTPError
import arena


def sample():
    role = dict(base="https://example.invalid/v1/",model="first",backup="second",shared=False,key="fake-only")
    return dict(roles=[role.copy() for _ in range(3)],styles=[[2,1,0],[3,2,1]],rounds=5,remember=False)


class Tests(unittest.TestCase):
    def test_profiles(self):
        with tempfile.TemporaryDirectory() as tmp:
            db = {}
            def vault(action,name,data=None):
                if action=="write":
                    db[name]=data
                elif action=="delete":
                    del db[name]
                else:
                    return db[name]
            def call(op,config=None,name="@last"):
                return arena.Profiles(Path(tmp),vault).handle(dict(op=op,name=name,config=config))
            cfg=sample()
            call("save",cfg)
            self.assertFalse(db)
            self.assertNotIn("key",call("load")["config"]["roles"][0])
            cfg["remember"]=True
            call("save",cfg)
            call("save",cfg,"test")
            self.assertEqual(len(db),2)
            self.assertNotIn("fake-only",Path(tmp,"profiles.json").read_text())
            self.assertEqual(call("load")["config"]["roles"],cfg["roles"])
            call("delete",name="test")
            self.assertEqual(len(db),1)
            file=Path(tmp,"profiles.json")
            file.write_text(file.read_text().replace("example.invalid","changed.invalid"))
            with self.assertRaises(ValueError):
                call("load")
            cfg["remember"]=False
            call("save",cfg)
            self.assertFalse(db)

    def test_urls(self):
        for url in ["http://example.invalid","https://foo:pass@example.invalid","https://x?a=b","file:///tmp","https://x#x","https://x\\evil"]:
            with self.assertRaises(ValueError):
                arena.address(url)
        self.assertEqual(arena.address("http://localhost:8080/v1/"),"http://localhost:8080/v1/chat/completions")
        self.assertIsNone(arena.NoRedirect().redirect_request())

    @patch("arena.build_opener")
    def test_api(self,opener):
        fn=opener.return_value.open
        body=dict(sample()["roles"][0],instruction="规则",record="测试")
        fn.return_value=io.BytesIO(arena.encode({"choices":[{"message":{"content":"完成"}}]}))
        self.assertEqual(arena.chat(body),{"text":"完成"})
        req=fn.call_args.args[0]
        self.assertEqual(req.get_header("Authorization"),"Bearer fake-only")
        self.assertEqual(json.loads(req.data)["messages"][1]["content"],"测试")
        fn.side_effect=HTTPError("https://example.invalid",503,"",{"Retry-After":"12"},io.BytesIO())
        self.assertEqual(arena.chat(body),dict(status=503,retry="12"))

    def test_http(self):
        class Socket:
            def makefile(self,*a):
                return io.BytesIO(self.raw)
            def sendall(self,data):
                self.output+=bytes(data)
        def send(path,token,origin="http://127.0.0.1:9000"):
            s=Socket()
            headers=f"Host: 127.0.0.1:9000\r\nOrigin: {origin}\r\nX-Arena: {token}\r\nContent-Type: application/json\r\nContent-Length: 2"
            s.raw=(path+" HTTP/1.0\r\n"+headers+"\r\n\r\n{}").encode()
            s.output=b""
            arena.Handler(s,("127.0.0.1",1),SimpleNamespace(host="127.0.0.1:9000"))
            return s.output
        for path in ["/","/app.js","/engine.js","/style.css"]:
            self.assertIn(b"200 OK",send("GET "+path,""))
        self.assertIn(b"404",send("GET /../arena.py",""))
        self.assertIn(b"403",send("POST /chat","wrong"))
        self.assertIn(b"403",send("POST /chat",arena.TOKEN,"https://external.invalid"))
        with patch("arena.chat",return_value={"text":"ok"}):
            self.assertIn(b'"ok"',send("POST /chat",arena.TOKEN))

    @unittest.skipUnless(sys.platform in ('darwin','win32'),'desktop only')
    def test_socket_when_permitted(self):
        try:
            http=arena.ThreadingHTTPServer(("127.0.0.1",0),arena.Handler)
        except PermissionError:
            if arena.os.getenv("CI"):
                raise
            self.skipTest("loopback forbidden")
        with http:
            from http.client import HTTPConnection
            from threading import Thread
            http.host="127.0.0.1:%d"%http.server_port
            thread=Thread(target=http.handle_request,daemon=True)
            thread.start()
            conn=HTTPConnection(http.host,timeout=4)
            conn.request("GET","/")
            self.assertIn(b"engine.js",conn.getresponse().read())
            conn.close()
            thread.join(4)
