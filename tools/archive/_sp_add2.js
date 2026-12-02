(async () => {
  const lib = window.api.library;
  const path = 'D:/kaifa/apks/mei/music';
  const a = await lib.addScanDir({ path });
  const b = await lib.getScanDirs();
  return JSON.stringify({ addResult: a, dirs: b });
})()