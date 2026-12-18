document.querySelectorAll('[data-copy]').forEach(button => {
  const code = button.parentElement.querySelector('code');
  const label = button.textContent;
  const status = document.createElement('span');
  status.setAttribute('role', 'status');
  status.className = 'sr';
  button.after(status);
  button.onclick = async () => {
    try {
      await navigator.clipboard.writeText(code.textContent);
      status.textContent = 'Command copied.';
      button.textContent = 'Copied';
    } catch {
      getSelection().selectAllChildren(code);
      status.textContent = 'Command selected. Use your device\u2019s Copy command.';
      button.textContent = 'Selected';
    }
    button.dataset.done = '';
    setTimeout(() => { button.textContent = label; delete button.dataset.done; status.textContent = ''; }, 2200);
  };
});
