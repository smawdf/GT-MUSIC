(async () => {
  const ls = Object.keys(localStorage).map(k => k + '=' + String(localStorage.getItem(k)).slice(0, 80));
  const dbs = (indexedDB.databases ? await indexedDB.databases() : []).map(d => d.name + ':' + d.version);
  return JSON.stringify({ ls, dbs });
})()