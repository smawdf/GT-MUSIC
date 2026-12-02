(() => {
  const t = (b) => (b.textContent || '');
  const btn = [...document.querySelectorAll('button')].find(b => t(b).includes('完成'));
  if (!btn) return 'no finish';
  btn.click();
  return location.hash;
})()