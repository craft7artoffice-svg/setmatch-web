// SetMatch shared script: mobile menu
{
  const hdr = document.getElementById('hdr'), burger = document.getElementById('burger');
  if (hdr && burger) burger.addEventListener('click', () => {
    const open = hdr.classList.toggle('open');
    burger.setAttribute('aria-expanded', open);
    burger.setAttribute('aria-label', open ? 'סגירת התפריט' : 'פתיחת התפריט');
  });
}
