function player(deck) {
  const frame = deck.querySelector('.frame');
  const play = deck.querySelector('#play');
  const timeline = deck.querySelector('input');
  const time = deck.querySelector('#time');
  const sun = deck.querySelector('#sun');
  const flock = deck.querySelector('#flock');
  const ratios = deck.querySelectorAll('[aria-pressed]');
  let position = 0;
  let animation;

  function draw(seconds) {
    position = seconds;
    timeline.value = Math.round(seconds * 10);
    timeline.setAttribute('aria-valuetext', seconds.toFixed(1) + ' seconds');
    time.textContent = '00:0' + seconds.toFixed(1);
    sun.setAttribute('cy', 197 - seconds * 20);
    flock.setAttribute('transform', 'translate(' + seconds * 40 + ' 0)');
  }

  function pause() {
    cancelAnimationFrame(animation);
    animation = null;
    play.setAttribute('aria-label', 'Play sample');
    play.querySelector('path').setAttribute('d', 'M3 1l13 8-13 8z');
  }

  play.onclick = () => {
    if (animation) return pause();
    const start = performance.now() - (position === 4 ? 0 : position * 1000);
    function tick(now) {
      draw(Math.min(4, Math.max(0, (now - start) / 1000)));
      if (position === 4) pause();
      else animation = requestAnimationFrame(tick);
    }
    play.setAttribute('aria-label', 'Pause sample');
    play.querySelector('path').setAttribute('d', 'M3 2h4v14H3zm8 0h4v14h-4z');
    animation = requestAnimationFrame(tick);
  };
  timeline.oninput = () => {
    pause();
    draw(timeline.valueAsNumber / 10);
  };
  ratios.forEach(button => {
    button.onclick = () => {
      ratios.forEach(option => option.setAttribute('aria-pressed', option === button));
      frame.dataset.ratio = button.textContent;
      deck.querySelector('#format').textContent =
        (button === ratios[0] ? 'Original' : 'Center crop') + ' · ' + button.textContent;
    };
  });
  document.addEventListener('visibilitychange', () => { if (document.hidden) pause(); });
  deck.querySelectorAll('[hidden]').forEach(node => { node.hidden = false; });
  draw(0);
}

function copyCommands(terminal) {
  const copy = terminal.querySelector('button');
  const status = terminal.querySelector('[role=status]');
  const code = terminal.querySelector('code');
  copy.hidden = false;
  copy.onclick = async () => {
    try {
      await navigator.clipboard.writeText(code.textContent);
      status.textContent = 'Commands copied.';
    } catch {
      getSelection().selectAllChildren(code);
      status.textContent = 'Commands selected. Use your device’s Copy command.';
    }
  };
}

function search(input) {
  const results = document.querySelector('#results');
  let index;
  input.oninput = async () => {
    const query = input.value.trim().toLowerCase();
    results.replaceChildren();
    if (!query) return;
    try {
      index ??= fetch(input.dataset.index).then(response => response.json());
      const data = await index;
      if (input.value.trim().toLowerCase() !== query) return;
      const matches = data.docs.filter(doc => (doc.title + ' ' + doc.text).toLowerCase().includes(query));
      for (const doc of matches.slice(0, 8)) {
        const link = document.createElement('a');
        link.textContent = doc.title;
        link.href = input.dataset.root + doc.location;
        results.append(link);
      }
      if (!matches.length) results.textContent = 'No matching sections.';
    } catch {
      index = null;
      results.textContent = 'Search unavailable. Try the links on this page.';
    }
  };
}

document.querySelectorAll('.deck').forEach(player);
document.querySelectorAll('.terminal').forEach(copyCommands);
document.querySelectorAll('#query').forEach(search);
