(() => {
  const t = (b) => (b.textContent || '');
  const btn = [...document.querySelectorAll('button')].find(b => t(b).includes('下一步'));
  if (!btn) return 'no 下一步';
  btn.click();
  return 'clicked 下一步';
})()