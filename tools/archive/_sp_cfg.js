(async () => {
  const all = await window.api.config.getAll();
  const flat = [];
  const walk = (o, p) => Object.entries(o).forEach(([k, v]) => {
    const key = p ? p + '.' + k : k;
    if (v && typeof v === 'object' && !Array.isArray(v)) walk(v, key); else flat.push(key + '=' + JSON.stringify(v).slice(0, 50));
  });
  walk(all.data || all, '');
  return JSON.stringify(flat.filter(x => /scan|dir|folder|library/i.test(x)).slice(0, 40));
})()