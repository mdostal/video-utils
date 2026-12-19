// Site motion, from the dostal-tools motion kit (motion-kit.js): the theme spreads from the theme button
// (dark-mode wipe) on every page, and sections that start below the fold rise into place once. The hero
// already staggers in with CSS, so it gets no second effect. Every effect has a still end state; none runs
// under prefers-reduced-motion or <html data-motion="reduce">. Without this script the page shows the same
// end state.
import { themeWipe, whenVisible, reducedMotion } from './motion-kit.js';

const KEY = 'video-utils-theme', root = document.documentElement, order = ['auto', 'light', 'dark'];
const mode = () => root.getAttribute('data-theme') || 'auto';
document.querySelectorAll('[data-theme-btn]').forEach((btn) => {
  const label = (m) => { const l = btn.querySelector('.lbl'); if (l) l.textContent = `Theme: ${m}`; btn.setAttribute('aria-label', `Colour theme: ${m}. Change theme`); };
  label(mode());
  btn.addEventListener('click', (event) => {
    const next = order[(order.indexOf(mode()) + 1) % order.length];
    // apply changes the theme synchronously: the wipe snapshots the page before and after it.
    themeWipe(() => (next === 'auto' ? root.removeAttribute('data-theme') : root.setAttribute('data-theme', next)), { from: event });
    try { next === 'auto' ? localStorage.removeItem(KEY) : localStorage.setItem(KEY, next); } catch {}
    label(next);
  });
});

// Scroll reveal: only what starts below the fold, so nothing on the first screen ever blinks out.
if (!reducedMotion()) {
  const below = [...document.querySelectorAll('[data-reveal]')].filter((el) => el.getBoundingClientRect().top > innerHeight);
  below.forEach((el) => el.classList.add('rv-wait'));
  below.forEach((el) => whenVisible(el, () => el.classList.replace('rv-wait', 'rv-in'), { threshold: 0.08 }));
  // Anything still waiting when the page is printed shows at once.
  addEventListener('beforeprint', () => below.forEach((el) => el.classList.remove('rv-wait')));
}
