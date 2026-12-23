export function observeFileTray() {
  const tray = document.querySelector<HTMLElement>('#tray')!;
  const observer = new IntersectionObserver(entries => {
    if (entries.some(entry => entry.isIntersecting)) start();
  }, { rootMargin: '400px' });

  function start() {
    observer.disconnect();
    tray.removeEventListener('focusin', start);
    tray.removeEventListener('pointerdown', start, true);
    initFileTray(tray);
  }
  tray.addEventListener('focusin', start);
  tray.addEventListener('pointerdown', start, true);
  observer.observe(tray);
}

function initFileTray(tray: HTMLElement) {
  const scene = tray.querySelector<HTMLElement>('.scene')!;
  const advance = tray.querySelector<HTMLButtonElement>('#advance')!;
  const replay = tray.querySelector<HTMLButtonElement>('#replay')!;
  const artwork = tray.querySelector<HTMLButtonElement>('#artwork')!;
  const deliverables = tray.querySelector<HTMLButtonElement>('#deliverables')!;
  const file = tray.querySelector<HTMLButtonElement>('#file')!;
  const shelf = tray.querySelector<HTMLElement>('.mini-shelf')!;
  const well = tray.querySelector<HTMLButtonElement>('#well')!;
  const contents = tray.querySelector<HTMLElement>('#contents')!;
  const card = tray.querySelector<HTMLElement>('#card')!;
  const grip = tray.querySelector<HTMLButtonElement>('#grip')!;
  const held = tray.querySelector<HTMLButtonElement>('#held')!;
  const sample = tray.querySelector<HTMLImageElement>('#sample')!;
  const reduced = matchMedia('(prefers-reduced-motion: reduce)');

  const steps = {
    ready: ['Park one file or a whole pile. Switch folders and drag out copies.', 'Park Cover.png', 'parked'],
    parked: ['Hotbar holds the file while you open another folder.', 'Open Deliverables', 'destination'],
    destination: ['Just the file stays in view. Drag it into Deliverables.', 'Copy here', 'copied'],
    hidden: ['The card is hidden. Hotbar still holds the file.', 'Show card', 'destination'],
    copied: ['Copied to Deliverables. The original is still in Artwork.', 'View original', 'original'],
    original: ['Here’s the original. Its copy is in Deliverables.', 'Replay', 'ready'],
  } as const;

  type Step = keyof typeof steps;
  type Point = { x: number; y: number };
  type Drag = { id: number; start: Point; origin: Point; moved: boolean } & (
    | { kind: 'card' }
    | { kind: 'file'; scale: number; target: HTMLElement; next: Step }
  );

  let step: Step = 'ready';
  let drag: Drag | undefined;
  let offset = { x: 0, y: 0 };

  function moveCard({ x, y }: Point) {
    const range = (scene.clientWidth - card.offsetWidth) / 2;
    const top = card.offsetTop;
    offset = {
      x: Math.max(-range, Math.min(range, x)),
      y: Math.max(-top, Math.min(scene.clientHeight - top - card.offsetHeight, y)),
    };
    card.style.transform = `translate(${offset.x}px, ${offset.y}px)`;
  }

  function place(animate = false) {
    if (step === 'hidden') return;
    const anchor = step === 'parked' ? '#row .thumb' : step === 'destination' ? '#card .thumb' : '#file img';
    const target = tray.querySelector<HTMLElement>(anchor)!.getBoundingClientRect();
    const rect = scene.getBoundingClientRect();
    sample.classList.toggle('glide', animate && !reduced.matches);
    sample.style.transform = `translate(${target.x - rect.x}px, ${target.y - rect.y}px) scale(${target.width / sample.offsetWidth})`;
  }

  function endDrag() {
    if (!drag) return;
    const current = drag;
    drag = undefined;
    if (current.kind === 'file') current.target.removeAttribute('data-over');
    if (scene.hasPointerCapture(current.id)) scene.releasePointerCapture(current.id);
  }

  function show(next: Step, animate = false) {
    endDrag();
    const focused = tray.querySelector(':focus-visible');
    step = next;
    tray.dataset.phase = step;
    const [cue, label] = steps[step];
    const done = step === 'copied' || step === 'original';
    const inArtwork = step === 'ready' || step === 'parked' || step === 'original';
    tray.querySelector('#cue')!.textContent = cue;
    advance.querySelector('span')!.textContent = label;
    advance.querySelector('svg')!.style.display = step === 'original' ? 'none' : '';
    replay.hidden = step === 'ready' || step === 'original';
    artwork.disabled = inArtwork || !done;
    deliverables.disabled = !inArtwork || step === 'ready';
    artwork.setAttribute('aria-current', String(inArtwork));
    deliverables.setAttribute('aria-current', String(!inArtwork));
    tray.querySelector('#folder-name')!.textContent = inArtwork ? 'Artwork' : 'Deliverables';
    tray.querySelector<HTMLElement>('#empty')!.hidden = inArtwork || done;
    file.hidden = !inArtwork && !done;
    file.disabled = step !== 'ready';
    file.setAttribute('aria-label', file.disabled ? 'Cover.png' : 'Park Cover.png in the tray');
    file.querySelector('img')!.style.visibility = step === 'copied' ? 'hidden' : '';
    shelf.hidden = step !== 'ready' && step !== 'parked';
    well.hidden = step !== 'ready';
    tray.querySelector<HTMLElement>('#row')!.hidden = step !== 'parked';
    card.hidden = step !== 'destination';
    if (step === 'ready') offset = { x: 0, y: 0 };
    if (!card.hidden) moveCard(offset);
    sample.hidden = step === 'hidden';
    sample.classList.toggle('moving', step === 'ready' || step === 'destination');
    place(animate);
    if (focused && (focused.matches(':disabled') || focused.closest('[hidden]'))) {
      advance.focus({ preventScroll: true });
    }
  }

  function onPress(button: HTMLButtonElement, action: (pointer: boolean) => void) {
    button.addEventListener('click', event => action(event.detail > 0));
    button.addEventListener('pointerup', event => {
      if (event.pointerType === 'touch' && event.isPrimary && !button.disabled && over(button, event)) action(true);
    });
    button.addEventListener('touchend', event => {
      if (event.cancelable) event.preventDefault();
    }, { passive: false });
  }

  function followClick(pointer: boolean) {
    return pointer && (step === 'ready' || step === 'destination' || sample.getAnimations().length > 0);
  }

  onPress(advance, pointer => show(steps[step][2], followClick(pointer)));
  onPress(replay, pointer => show('ready', pointer && step === 'parked'));
  onPress(well, pointer => show('parked', pointer));
  file.addEventListener('click', () => show('parked'));
  held.addEventListener('click', () => show('copied'));
  onPress(deliverables, pointer => show(step === 'original' ? 'copied' : 'destination', followClick(pointer)));
  onPress(artwork, pointer => show('original', followClick(pointer)));
  onPress(tray.querySelector<HTMLButtonElement>('#clear')!, pointer => show('ready', pointer));
  onPress(tray.querySelector<HTMLButtonElement>('#hide')!, () => show('hidden'));

  function pickup(event: PointerEvent) {
    if (drag || !event.isPrimary || event.button !== 0) return;
    const { pointerId: id, clientX: x, clientY: y } = event;
    const start = { x, y };
    if (event.currentTarget === grip) {
      drag = { kind: 'card', id, start, origin: offset, moved: false };
    } else {
      if (step !== 'ready' && step !== 'destination') return;
      const image = sample.getBoundingClientRect();
      const rect = scene.getBoundingClientRect();
      const origin = { x: image.x - rect.x, y: image.y - rect.y };
      const scale = image.width / sample.offsetWidth;
      sample.classList.remove('glide');
      sample.style.transform = `translate(${origin.x}px, ${origin.y}px) scale(${scale})`;
      drag = {
        kind: 'file', id, start, origin, scale, moved: false,
        target: step === 'ready' ? shelf : contents, next: step === 'ready' ? 'parked' : 'copied',
      };
    }
    scene.setPointerCapture(id);
  }

  function over(target: HTMLElement, { clientX, clientY }: PointerEvent) {
    const { left, right, top, bottom } = target.getBoundingClientRect();
    return clientX >= left && clientX <= right && clientY >= top && clientY <= bottom;
  }

  const handles: HTMLElement[] = [file, held, sample, grip];
  for (const item of handles) item.addEventListener('pointerdown', pickup);
  scene.addEventListener('pointermove', event => {
    if (drag?.id !== event.pointerId) return;
    const dx = event.clientX - drag.start.x;
    const dy = event.clientY - drag.start.y;
    if (!drag.moved && Math.hypot(dx, dy) < 4) return;
    drag.moved = true;
    const x = drag.origin.x + dx;
    const y = drag.origin.y + dy;
    if (drag.kind === 'file') {
      drag.target.toggleAttribute('data-over', over(drag.target, event));
      sample.style.transform = `translate(${x}px, ${y}px) scale(${drag.scale})`;
    } else {
      moveCard({ x, y });
      place();
    }
  });
  scene.addEventListener('pointerup', event => {
    if (drag?.id !== event.pointerId) return;
    const current = drag;
    endDrag();
    if (current.kind === 'file') {
      const tap = !current.moved && Math.hypot(event.clientX - current.start.x, event.clientY - current.start.y) < 4;
      if (tap || over(current.target, event)) show(current.next, true);
      else place(true);
    } else if (!current.moved) {
      moveCard({ x: 0, y: 0 });
      place();
    }
  });
  function cancelDrag() {
    if (!drag) return;
    if (drag.kind === 'card') moveCard(drag.origin);
    endDrag();
    place();
  }
  scene.addEventListener('lostpointercapture', cancelDrag);
  scene.addEventListener('pointercancel', cancelDrag);
  window.addEventListener('blur', cancelDrag);
  window.addEventListener('keydown', event => {
    if (event.key !== 'Escape') return;
    if (drag) cancelDrag();
    else if (tray.contains(document.activeElement)) {
      show('ready');
      advance.focus({ preventScroll: true });
    }
  });
  grip.addEventListener('keydown', event => {
    const delta = { ArrowLeft: [-12, 0], ArrowRight: [12, 0], ArrowUp: [0, -12], ArrowDown: [0, 12] }[event.key];
    if (!delta) return;
    event.preventDefault();
    moveCard({ x: offset.x + delta[0], y: offset.y + delta[1] });
    place();
  });
  grip.addEventListener('click', () => {
    moveCard({ x: 0, y: 0 });
    place();
  });
  new ResizeObserver(() => {
    cancelDrag();
    if (!card.hidden) moveCard(offset);
    place();
  }).observe(scene);
  show('ready');
}
