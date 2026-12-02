(() => {
  const keys = Object.keys(window).filter(k => /api|electron|ipc|bridge|desktop|native|dsh/i.test(k));
  const info = {};
  for (const k of keys) {
    const v = window[k];
    if (v && typeof v === 'object') info[k] = Object.keys(v).slice(0, 40);
    else info[k] = typeof v;
  }
  return JSON.stringify(info, null, 1);
})()