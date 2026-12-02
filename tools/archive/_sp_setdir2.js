(async () => {
  try {
    const cfg = window.api.config, lib = window.api.library;
    const p = 'D:/kaifa/apks/mei/music';
    const out = {};
    try { out.setObj = await cfg.set({ key: 'library.scanDirs', value: [p] }); } catch (e) { out.setObjErr = String(e && e.message || e); }
    try { out.getObj = await cfg.get({ key: 'library.scanDirs' }); } catch (e) { out.getObjErr = String(e && e.message || e); }
    try { out.dirs = await lib.getScanDirs(); } catch (e) { out.dirsErr = String(e && e.message || e); }
    return JSON.stringify(out);
  } catch (e) {
    return 'OUTER ' + String(e && e.stack || e);
  }
})()