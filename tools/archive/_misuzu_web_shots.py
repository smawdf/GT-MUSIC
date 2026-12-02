import asyncio
from playwright.async_api import async_playwright
OUT="D:/kaifa/gt_listen/shots"
async def main():
    async with async_playwright() as p:
        b = await p.chromium.launch(channel="chromium", args=["--enable-unsafe-swiftshader"])
        ctx = await b.new_context(viewport={"width":390,"height":844}, device_scale_factor=2, is_mobile=True, has_touch=True)
        pg = await ctx.new_page()
        await pg.goto("http://127.0.0.1:8911/", wait_until="load", timeout=60000)
        await pg.wait_for_timeout(12000)
        cnt = await pg.evaluate("document.querySelectorAll('canvas').length")
        print("CANVAS", cnt)
        await pg.screenshot(path=OUT+"/misuzu_web_01.png")
        print("SIZE", len(open(OUT+"/misuzu_web_01.png","rb").read()))
        await b.close()
asyncio.run(main())
