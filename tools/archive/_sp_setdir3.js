(async () => {
  try {
    const cfg = window.api.config, lib = window.api.library;
    const p = 'D:/kaifa/apks/mei/music';
    const out = {};
    try { out.set = await cfg.set('library.scanDirs', [p]); } catch (e) { out.setErr = String(e && e.message || e); }
    try { out.get = await cfg.get('library.scanDirs'); } catch (e) { out.getErr = String(e && e.message || e); }
    try { out.dirs = await lib.getScanDirs(); } catch (e) { out.dirsErr = String(e && e.message || e); }
    return JSON.stringify(out);
  } catch (e) { return 'OUTER ' + String(e && e.stack || e); }
})()