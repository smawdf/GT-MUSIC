(async () => {
  const lib = window.api.library;
  let dirs = [];
  try { dirs = await lib.getScanDirs(); } catch (e) { dirs = ['err:' + e.message]; }
  if (!Array.isArray(dirs)) dirs = [];
  if (!dirs.includes('D:/kaifa/apks/mei/music')) {
    try { await lib.addScanDir('D:/kaifa/apks/mei/music'); } catch (e) { return 'addScanDir err: ' + e.message; }
  }
  try { await lib.scan(); } catch (e) { return 'scan err: ' + e.message; }
  const count = await lib.getTrackCount();
  return JSON.stringify({ dirs: await lib.getScanDirs(), count });
})()