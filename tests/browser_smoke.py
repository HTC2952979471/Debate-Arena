"""CI browser smoke test. No external model calls."""
import sys
import tempfile
import threading
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
import arena
from playwright.sync_api import sync_playwright, expect


def mock(body):
    if "中立评委" in body["instruction"]:
        return {"text":"正方：26,28,21,13\n反方：28,24,20,14\n正方回应切题，反方论据略有不足。"}
    return {"text":"收到赛果" if "比赛已结束" in body["instruction"] else "模拟发言"}


with tempfile.TemporaryDirectory() as folder, sync_playwright() as pw:
    arena.store=arena.Profiles(Path(folder))
    arena.chat=mock
    with arena.ThreadingHTTPServer(("127.0.0.1",0),arena.Handler) as http:
        http.host=f"127.0.0.1:{http.server_port}"
        threading.Thread(target=http.serve_forever,daemon=True).start()
        browser=pw.chromium.launch()
        page=browser.new_page()
        page.set_default_timeout(10000)
        errors=[]
        page.on("pageerror",lambda exc: errors.append(str(exc)))
        page.goto("http://"+http.host+"/#"+arena.TOKEN)
        page.locator("#settings").click()
        page.locator(".base").first.fill("https://example.invalid/v1")
        page.locator(".model").first.fill("test-model")
        page.locator(".key").first.fill("test-secret")
        page.locator("#apply").click()
        page.locator("#rounds").fill("1")
        page.locator("#rounds").press("Tab")
        page.locator("#play").click()
        expect(page.locator("#phase")).to_have_text("比赛结束")
        expect(page.locator("article")).to_have_count(5)
        expect(page.locator(".side2")).to_contain_text("正方胜")
        page.reload()
        expect(page.locator("#rounds")).to_have_value("1")
        page.locator("#settings").click()
        expect(page.locator(".model").first).to_have_value("test-model")
        expect(page.locator(".key").first).to_have_value("")
        assert not errors,errors
        browser.close()
        http.shutdown()
