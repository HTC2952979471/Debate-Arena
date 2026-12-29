import json
import os
import re
import secrets
import sys
import ssl
import tempfile
import threading
import webbrowser
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.error import HTTPError
from urllib.parse import urlsplit
from urllib.request import HTTPRedirectHandler, HTTPSHandler, Request, build_opener

from vault import credential

ROOT = Path(__file__).resolve().parent / "web"
LAST = "@last"
TOKEN = secrets.token_hex(32)
LOCK = threading.Lock()


def encode(value):
    return json.dumps(value, ensure_ascii=False).encode()


def address(url):
    if not isinstance(url, str) or re.search(r'[\s\\?#@\x00-\x1f]', url) or len(url) > 1024:
        raise ValueError
    p = urlsplit(url)
    if not p.hostname or p.port == 0 or '%' in p.netloc:
        raise ValueError
    if p.scheme != "https" and not (p.scheme == "http" and p.hostname in ("localhost", "127.0.0.1", "::1")):
        raise ValueError
    base = url.rstrip("/")
    return base if base.endswith("/chat/completions") else base + "/chat/completions"


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, *args):
        return None


def chat(body):
    url = address(body["base"])
    model, token = body["model"].strip(), body["key"].strip()
    if not model or len(model) > 160 or not token.isascii() or any(ord(ch)<32 for ch in token):
        raise ValueError
    payload = encode(dict(model=model, stream=False, messages=[
        {"role":"system", "content":body["instruction"]},
        {"role":"user", "content":body["record"]}]))
    req = Request(url, data=payload, headers={"Content-Type":"application/json"})
    if token:
        req.add_header("Authorization", "Bearer " + token)
    try:
        context = ssl.create_default_context()
        if sys.platform=="darwin" and Path("/etc/ssl/cert.pem").is_file():
            context.load_verify_locations("/etc/ssl/cert.pem")
        with build_opener(NoRedirect(), HTTPSHandler(context=context)).open(req, timeout=180) as resp:
            choice = json.loads(resp.read(4000000))["choices"][0]
            answer = choice["message"]["content"].strip()
            if choice.get("finish_reason") not in (None,"stop") or not 0 < len(answer) <= 5000:
                raise ValueError
            return {"text":answer}
    except HTTPError as e:
        e.close()
        return {"status":e.code, "retry":e.headers.get("Retry-After","")[:80]}
    except OSError:
        return {"error":"无法连接模型服务，请检查网络、证书及接口地址。"}
    except (ValueError, TypeError, KeyError, IndexError, AttributeError):
        return {"error":"模型回复为空、过长、被截断或格式不兼容。"}


class Profiles:
    def __init__(self, folder, vault=credential):
        self.path = folder / "profiles.json"
        self.vault = vault
        self.cache = {}

    def handle(self, body):
        op, name = body["op"], body.get("name",LAST)
        if not name.strip() or len(name)>40:
            raise ValueError
        rows = json.loads(self.path.read_text("utf-8")) if self.path.exists() else {}
        row = rows.get(name,{})
        old = row.get("secret")
        if op == "load":
            if not row and name != LAST:
                raise ValueError
            if old:
                if old not in self.cache:
                    try:
                        self.cache[old] = json.loads(self.vault("read",old))
                    except OSError:
                        return dict(config=row,names=sorted(k for k in rows if k!=LAST),
                                    warning="系统凭据库未能读取密钥。请重新填写后保存，或重新启动并允许访问。")
                secret = self.cache[old]
                if secret["bases"] != [p["base"] for p in row["roles"]]:
                    raise ValueError
                for p,k in zip(row["roles"],secret["keys"]):
                    p["key"] = k
        elif op in ("save","delete"):
            new = None
            if op == "delete":
                rows.pop(name,None)
                row = {}
            else:
                cfg = body["config"]
                roles, keys = [], []
                for i,src in enumerate(cfg["roles"]):
                    p = {k:src[k].strip() for k in ("base","model","backup")}
                    if p["base"]:
                        address(p["base"])
                    p["shared"] = bool(i and src["shared"])
                    keys.append(src["key"].strip() if not p["shared"] else "")
                    roles.append(p)
                if len(roles)!=3 or not 1 <= cfg["rounds"] <= 50:
                    raise ValueError
                styles = [[int(x) for x in side] for side in cfg["styles"]]
                if len(styles)!=2 or any(len(s)!=3 or not all(0<=x<n for x,n in zip(s,[7,3,3])) for s in styles):
                    raise ValueError
                row = dict(roles=roles, styles=styles, rounds=int(cfg["rounds"]), remember=bool(cfg["remember"]))
                if row["remember"] and any(keys):
                    secret = dict(bases=[p["base"] for p in roles],keys=keys)
                    if old and self.cache.get(old)==secret:
                        new = old
                    else:
                        new = secrets.token_hex(16)
                        self.vault("write",new,encode(secret))
                        self.cache[new] = secret
                    row["secret"] = new
                rows[name] = row
            try:
                self.write(rows)
            except Exception:
                if new and new!=old:
                    self.vault("delete",new)
                raise
            if old and old!=new:
                self.cache.pop(old,None)
                self.vault("delete",old)
        else:
            raise ValueError
        return dict(config=row, names=sorted(k for k in rows if k!=LAST))

    def write(self,rows):
        self.path.parent.mkdir(mode=0o700,parents=True,exist_ok=True)
        with tempfile.NamedTemporaryFile(dir=self.path.parent,delete=False) as f:
            f.write(encode(rows))
        os.replace(f.name,self.path)


store = Profiles(Path(os.getenv("LOCALAPPDATA") or Path.home()/"Library"/"Application Support")/"DebateArena3")


class Handler(BaseHTTPRequestHandler):
    def log_message(self,*args):
        pass

    def send(self, data, mime="application/json", code=200):
        self.send_response(code)
        self.send_header("Content-Type",mime+"; charset=utf-8")
        self.send_header("Cache-Control","no-store")
        self.send_header("Content-Length",str(len(data)))
        self.send_header("Content-Security-Policy","default-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'; object-src 'none'")
        self.send_header("Referrer-Policy","no-referrer")
        self.send_header("X-Content-Type-Options","nosniff")
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        types = {"/":"text/html","/app.js":"text/javascript","/engine.js":"text/javascript","/style.css":"text/css"}
        if self.headers.get("Host")!=self.server.host or self.path not in types:
            return self.send(b"{}",code=404)
        self.send((ROOT/("index.html" if self.path=="/" else self.path[1:])).read_bytes(),types[self.path])

    def do_POST(self):
        if (self.headers.get("Host")!=self.server.host or self.headers.get("Origin")!="http://"+self.server.host
                or self.headers.get("X-Arena")!=TOKEN or self.headers.get("Content-Type")!="application/json"):
            return self.send(b"{}",code=403)
        try:
            length = int(self.headers["Content-Length"])
            if not 0 < length <= 4000000:
                raise ValueError
            body = json.loads(self.rfile.read(length))
            if self.path=="/chat":
                result = chat(body)
            elif self.path=="/profiles":
                with LOCK:
                    result = store.handle(body)
            elif self.path=="/quit":
                result = {}
                threading.Thread(target=self.server.shutdown).start()
            else:
                return self.send(b"{}",code=404)
        except OSError:
            result = {"error":"配置文件或系统凭据库操作失败，请检查权限及密钥长度。"}
        except Exception:
            result = {"error":"请检查配置和接口地址。仅支持 HTTPS 或本机 HTTP，不允许账号、参数、片段。"}
        try:
            self.send(encode(result))
        except OSError:
            pass


if __name__ == "__main__":
    with ThreadingHTTPServer(("127.0.0.1",0),Handler) as server:
        server.host = "127.0.0.1:%d" % server.server_port
        url = "http://"+server.host+"/#"+TOKEN
        print("Debate Arena 3.0  |  Ctrl+C to stop. Private local URL:",url,flush=True)
        threading.Timer(0.25,webbrowser.open,args=(url,)).start()
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            pass
