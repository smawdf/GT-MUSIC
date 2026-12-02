(() => {
  const s = JSON.parse(localStorage.getItem('settings') || '{}');
  const walk = (o, p = '') => Object.entries(o).map(([k, v]) => (v && typeof v === 'object' && !Array.isArray(v)) ? walk(v, p + k + '.') : (p + k + '=' + JSON.stringify(v).slice(0, 60)));
  return JSON.stringify(walk(s).flat().slice(0, 120), null, 1);
})()