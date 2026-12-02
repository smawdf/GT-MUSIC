(async () => {
  const cfg = window.api.config, lib = window.api.library;
  const p = 'D:/kaifa/apks/mei/music';
  let setRes = null;
  try { setRes = await cfg.set({ key: 'library.scanDirs', value: [p] }); } catch (e) { setRes = 'obj err: ' + e.message; }
  if (!setRes || setRes.success === false) {
    try { setRes = await cfg.set('library.scanDirs', [p]); } catch (e) { setRes = 'pos err: ' + e.message; }
  }
  const after = await cfg.get({ key: 'library.scanDirs' });
  const dirs = await lib.getScanDirs();
  return JSON.stringify({ setRes, after, dirs });
})()