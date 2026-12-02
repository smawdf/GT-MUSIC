import asyncio
from playwright.async_api import async_playwright
async def main():
    async with async_playwright() as p:
        b = await p.chromium.launch(args=["--enable-unsafe-swiftshader","--use-angle=swiftshader"])
        ctx = await b.new_context(viewport={"width":390,"height":844}, is_mobile=True, has_touch=True)
        pg = await ctx.new_page()
        errs=[]
        pg.on("pageerror", lambda e: errs.append("PAGEERR "+str(e)[:300]))
        pg.on("requestfailed", lambda r: errs.append("REQFAIL "+r.url[:120]+" "+str(r.failure)))
        await pg.goto("http://127.0.0.1:8911/", wait_until="load", timeout=60000)
        await pg.wait_for_timeout(12000)
        html = await pg.evaluate("document.body.innerHTML.slice(0,600)")
        cnt = await pg.evaluate("document.querySelectorAll('canvas').length")
        sizes = await pg.evaluate("Array.from(document.querySelectorAll('canvas')).map(c=>c.width+'x'+c.height)")
        txt = await pg.evaluate("document.body.innerText.slice(0,200)")
        print("CANVAS", cnt, sizes, "TEXT", repr(txt))
        print("HTML", html[:400])
        print("ERRS", " || ".join(errs[:5]))
        await b.close()
asyncio.run(main())
