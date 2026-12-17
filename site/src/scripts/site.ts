const reduceMotion = matchMedia('(prefers-reduced-motion: reduce)');
const heroStage = document.querySelector<HTMLElement>('[data-flip]');
const previewStage = document.querySelector<HTMLElement>('.preview .stage');

function paintColourway(cw: string) {
  if (heroStage) heroStage.dataset.cw = cw;
  if (previewStage) previewStage.dataset.cw = cw;
}

let stopAutoFlip = () => {};

function initShelf(stage: HTMLElement) {
  const shelf = stage.querySelector<HTMLElement>('.shelf')!;
  const strip = shelf.querySelector<HTMLElement>('.strip')!;
  const title = shelf.querySelector<HTMLElement>('[data-title]')!;
  const grids = [...shelf.querySelectorAll<HTMLElement>('.grid')];
  const dots = [...shelf.querySelectorAll<HTMLElement>('[data-dot]')];
  const last = grids.length - 1;
  let index = 0;

  function show(next: number, instant = false) {
    next = Math.max(0, Math.min(last, next));
    if (next === index) return;
    index = next;
    const fade = reduceMotion.matches && !instant;
    strip.classList.toggle('instant', instant || reduceMotion.matches);
    strip.style.setProperty('--i', String(index));
    if (fade) strip.animate([{ opacity: 0 }, { opacity: 1 }], { duration: 150, easing: 'ease-out' });
    grids.forEach((g, i) => (g.inert = i !== index));
    dots.forEach((d, i) => d.classList.toggle('on', i === index));
    title.textContent = grids[index].dataset.title ?? '';
    stage.dataset.cw = grids[index].dataset.page ?? 'original';
  }

  let timer = 0;
  stopAutoFlip = () => clearTimeout(timer);
  const autoFlip = (step: number) => {
    timer = window.setTimeout(() => {
      show(step % grids.length);
      if (step < grids.length) autoFlip(step + 1);
    }, 2500);
  };
  if (!reduceMotion.matches) {
    const io = new IntersectionObserver((entries) => {
      if (!entries.some((e) => e.isIntersecting)) return;
      io.disconnect();
      autoFlip(1);
    }, { threshold: 0.6 });
    io.observe(shelf);
  }

  let acc = 0;
  let locked = false;
  let idle = 0;
  shelf.addEventListener('wheel', (e) => {
    stopAutoFlip();
    const delta = Math.abs(e.deltaX) > Math.abs(e.deltaY) ? e.deltaX : e.deltaY;
    const atEdge = (delta < 0 && index === 0) || (delta > 0 && index === last);
    if (atEdge && !locked) return;
    e.preventDefault();
    clearTimeout(idle);
    idle = window.setTimeout(() => { locked = false; acc = 0; }, 180);
    if (locked) return;
    acc += delta;
    if (Math.abs(acc) > 40) {
      show(index + Math.sign(acc));
      locked = true;
      acc = 0;
    }
  }, { passive: false });

  let startX = 0;
  let startY = 0;
  shelf.addEventListener('touchstart', (e) => {
    stopAutoFlip();
    startX = e.touches[0].clientX;
    startY = e.touches[0].clientY;
  }, { passive: true });
  shelf.addEventListener('touchend', (e) => {
    const dx = e.changedTouches[0].clientX - startX;
    const dy = e.changedTouches[0].clientY - startY;
    if (Math.abs(dx) > 40 && Math.abs(dx) > Math.abs(dy) * 1.2) show(index - Math.sign(dx));
  }, { passive: true });

  const keys: Record<string, (i: number) => number> = {
    ArrowRight: (i) => i + 1, ArrowDown: (i) => i + 1, PageDown: (i) => i + 1,
    ArrowLeft: (i) => i - 1, ArrowUp: (i) => i - 1, PageUp: (i) => i - 1,
    Home: () => 0, End: () => last,
  };
  shelf.addEventListener('keydown', (e) => {
    const move = keys[e.key];
    if (!move || (e.target as HTMLElement).closest('button')) return;
    e.preventDefault();
    stopAutoFlip();
    show(move(index), true);
  });
  dots.forEach((dot, i) => dot.addEventListener('click', () => { stopAutoFlip(); show(i); }));
}

function initPicker() {
  for (const input of document.querySelectorAll<HTMLInputElement>('input[name="colourway"]')) {
    input.addEventListener('change', () => { stopAutoFlip(); paintColourway(input.value); });
  }
}

const drumSteps = [
  [1, 1, 0, 1],
  [0.78, 0.469, 86, 0.5],
  [0.594, 0.234, 138, 0.24],
  [0.469, 0.094, 166, 0.1],
  [0.42, 0.05, 178, 0],
];

function initDrum(drum: HTMLElement) {
  const section = drum.closest<HTMLElement>('[data-colourways]')!;
  const track = section.parentElement!;
  const items = [...drum.querySelectorAll<HTMLElement>('.item')];
  const tiles = items.map((item) => item.querySelector<HTMLElement>('.tile')!);
  const name = document.querySelector<HTMLElement>('[data-drum-name]')!;
  const pos = document.querySelector<HTMLElement>('[data-drum-pos]')!;
  const last = items.length - 1;
  let selected = 0;
  let frame = 0;
  let settle = 0;
  let touching = false;

  const itemHeight = () => items[0].offsetHeight || 86;
  const spins = () => !reduceMotion.matches && drum.offsetParent !== null;
  const travelled = () => parseFloat(getComputedStyle(section).top) - track.getBoundingClientRect().top;
  const turned = () => (spins() ? Math.max(0, Math.min(last, travelled() / itemHeight())) : 0);
  const centred = () => Math.round(turned());
  const pinned = () => {
    const at = travelled() / itemHeight();
    return at > -0.5 && at < last + 0.5;
  };

  function label(i: number) {
    const text = items[i].getAttribute('aria-label');
    if (name.textContent === text) return;
    name.textContent = text;
    pos.textContent = `${i + 1} / ${items.length}`;
  }

  function paint() {
    frame = 0;
    if (reduceMotion.matches) {
      tiles.forEach((t) => { t.style.transform = ''; t.style.opacity = ''; });
      return;
    }
    const h = itemHeight();
    const at = turned();
    drum.scrollTop = at * h;
    label(Math.round(at));
    tiles.forEach((tile, i) => {
      const d = i - at;
      const a = Math.min(Math.abs(d), drumSteps.length - 1);
      const lo = Math.floor(a);
      const hi = Math.min(lo + 1, drumSteps.length - 1);
      const f = a - lo;
      const [sx, sy, off, op] = drumSteps[lo].map((v, k) => v + (drumSteps[hi][k] - v) * f);
      tile.style.transform = `translateY(${Math.sign(d) * (off - h * a)}px) scale(${sx}, ${sy})`;
      tile.style.opacity = String(op);
    });
  }

  function select(i: number) {
    if (i === selected) return;
    items[selected].setAttribute('aria-selected', 'false');
    selected = i;
    items[i].setAttribute('aria-selected', 'true');
    drum.setAttribute('aria-activedescendant', items[i].id);
    label(i);
    stopAutoFlip();
    paintColourway(items[i].dataset.value ?? 'original');
  }

  function goTo(i: number) {
    i = Math.max(0, Math.min(last, i));
    if (reduceMotion.matches) return select(i);
    scrollTo({ top: scrollY + i * itemHeight() - travelled(), behavior: 'smooth' });
  }

  function rest() {
    if (touching || !pinned()) return;
    const i = centred();
    select(i);
    if (Math.abs(turned() - i) > 0.01) goTo(i);
  }

  const onScroll = () => {
    if (!spins()) return;
    if (!frame) frame = requestAnimationFrame(paint);
    clearTimeout(settle);
    settle = window.setTimeout(rest, 140);
  };
  const onTouch = (e: TouchEvent) => {
    touching = e.touches.length > 0;
    if (!touching) onScroll();
  };
  addEventListener('scroll', onScroll, { passive: true });
  for (const type of ['touchstart', 'touchend', 'touchcancel'] as const) addEventListener(type, onTouch, { passive: true });
  drum.addEventListener('keydown', (e) => {
    const step = { ArrowDown: 1, ArrowUp: -1 }[e.key];
    if (!step) return;
    e.preventDefault();
    goTo((reduceMotion.matches ? selected : centred()) + step);
  });
  items.forEach((item, i) => item.addEventListener('click', () => goTo(i)));
  document.querySelectorAll<HTMLButtonElement>('[data-step]').forEach((b) =>
    b.addEventListener('click', () => goTo(centred() + Number(b.dataset.step))),
  );
  reduceMotion.addEventListener('change', paint);
  paint();
}

function initForms() {
  for (const form of document.querySelectorAll<HTMLFormElement>('[data-email-form]')) {
    form.addEventListener('submit', async (e) => {
      e.preventDefault();
      const status = form.closest('[data-form-scope]')?.querySelector<HTMLElement>('[data-status]');
      const buttons = form.querySelectorAll('button');
      const data = new FormData(form);
      buttons.forEach((b) => (b.disabled = true));
      let message = 'Something went wrong. Try again.';
      try {
        const res = await fetch(form.action, {
          method: 'POST',
          headers: { 'content-type': 'application/json' },
          body: JSON.stringify({ email: data.get('email'), intent: data.get('intent') }),
        });
        if (res.ok) {
          const sent = form.nextElementSibling as HTMLElement | null;
          form.hidden = true;
          if (sent) sent.hidden = false;
          message = '';
        } else if (res.status === 400) {
          message = 'Check the address and try again.';
        } else if (res.status === 429) {
          message = 'Too many tries. Try again in a few minutes.';
        }
      } catch {}
      buttons.forEach((b) => (b.disabled = false));
      if (status && message) status.textContent = message;
    });
  }
}

function initCopy() {
  for (const button of document.querySelectorAll<HTMLButtonElement>('[data-copy]')) {
    let reset = 0;
    button.addEventListener('click', async () => {
      try {
        await navigator.clipboard.writeText(button.dataset.copy ?? '');
      } catch {
        return;
      }
      const live = button.querySelector<HTMLElement>('[data-copied]');
      button.classList.add('copied');
      if (live) live.textContent = 'Copied';
      clearTimeout(reset);
      reset = window.setTimeout(() => {
        button.classList.remove('copied');
        if (live) live.textContent = '';
      }, 1500);
    });
  }
}

function initNotifyLinks() {
  const input = document.querySelector<HTMLInputElement>('#notify input[type="email"]');
  if (!input) return;
  for (const link of document.querySelectorAll<HTMLAnchorElement>('[data-focus-email]')) {
    link.addEventListener('click', (e) => {
      e.preventDefault();
      input.scrollIntoView({ behavior: reduceMotion.matches ? 'auto' : 'smooth', block: 'center' });
      input.focus({ preventScroll: true });
    });
  }
}

if (heroStage) initShelf(heroStage);
initPicker();
const drum = document.querySelector<HTMLElement>('[data-drum]');
if (drum) initDrum(drum);
initForms();
initCopy();
initNotifyLinks();
