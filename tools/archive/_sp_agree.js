(() => {
  const text = (b) => (b.textContent || '');
  const cont = [...document.querySelectorAll('button')].find(b => text(b).includes('同意并继续'));
  if (!cont) return 'no button';
  cont.click();
  return 'clicked, disabled=' + cont.disabled;
})()