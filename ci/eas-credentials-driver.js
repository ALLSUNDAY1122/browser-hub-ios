// Drives `eas credentials -p ios` in a pty to set up iOS signing
// credentials for Browser Hub using the ASC API key already stored in EAS.
//
// Modes:
//   observe  - spawn, collect output for a few seconds, print it, exit.
//              Used to learn the exact menu wording before automating.
//   setup    - answer menus by matching option text (see RULES).
//
// The driver never prints secret values; EAS CLI output contains only
// identifiers (key IDs, serials), which are safe to log.

const pty = require('node-pty');

const MODE = process.argv[2] || 'observe';
const TIMEOUT_MS = MODE === 'observe' ? 30000 : 240000;

function stripAnsi(s) {
  return s
    .replace(/\x1b\[[0-9;?]*[a-zA-Z]/g, '')
    .replace(/\x1b\][^\x07]*\x07/g, '')
    .replace(/\r/g, '');
}

// Desired menu choices, in priority order. Each entry matches option text
// (case-insensitive substring). The driver picks the first matching option
// in the currently displayed menu.
const PREFERENCES = [
  'set up all required credentials',
  'use existing app store connect api key',
  'tv4back557', // Admin ASC API key stored in EAS
  '389a17375adc0bcc68abf60569fcabc2', // existing distribution cert serial
  'browserhubpoc_appstore_eas', // portal-created profile for main bundle id
  'use existing provisioning profile',
  'set up a new provisioning profile',
  'generate a new provisioning profile',
  'use existing distribution certificate',
  'production',
  'jp.allsunday1122.browserhubpoc',
];

const child = pty.spawn('eas', ['credentials', '-p', 'ios'], {
  name: 'xterm-color',
  cols: 120,
  rows: 40,
  cwd: process.cwd(),
  env: { ...process.env, TERM: 'xterm-color' },
});

let buffer = '';
let lastMenuSignature = '';
let settleTimer = null;
let finished = false;

function currentMenu(text) {
  // Inquirer renders: "? <prompt>" line, then option lines, selected one
  // prefixed with "❯". Take the last prompt block in the buffer.
  const lines = text.split('\n');
  let promptIdx = -1;
  for (let i = lines.length - 1; i >= 0; i--) {
    if (/^\?\s/.test(lines[i].trim())) { promptIdx = i; break; }
  }
  if (promptIdx === -1) return null;
  const prompt = lines[promptIdx].trim();
  const options = [];
  let selected = 0;
  for (let i = promptIdx + 1; i < lines.length; i++) {
    const raw = lines[i];
    const trimmed = raw.trim();
    if (!trimmed) continue;
    if (/^\?\s/.test(trimmed)) break;
    const isSel = trimmed.startsWith('❯');
    const label = trimmed.replace(/^❯\s*/, '').trim();
    if (!label) continue;
    if (isSel) selected = options.length;
    options.push(label);
  }
  if (options.length === 0) return null;
  return { prompt, options, selected };
}

function handleMenu() {
  if (MODE !== 'setup' || finished) return;
  const text = stripAnsi(buffer);
  const menu = currentMenu(text);
  if (!menu) return;
  const signature = menu.prompt + '|' + menu.options.join('|');
  if (signature === lastMenuSignature) return;

  // Yes/No confirmations are rendered as input prompts, not menus.
  let target = -1;
  for (const pref of PREFERENCES) {
    const idx = menu.options.findIndex(o => o.toLowerCase().includes(pref));
    if (idx !== -1) { target = idx; break; }
  }
  if (target === -1) {
    console.log('[driver] no preferred option in menu:', menu.prompt, JSON.stringify(menu.options));
    lastMenuSignature = signature;
    return;
  }
  lastMenuSignature = signature;
  const downs = target - menu.selected;
  console.log(`[driver] menu "${menu.prompt}" -> choose "${menu.options[target]}" (downs=${downs})`);
  const key = downs >= 0 ? '\x1b[B' : '\x1b[A';
  for (let i = 0; i < Math.abs(downs); i++) child.write(key);
  setTimeout(() => child.write('\r'), 150);
}

child.onData(data => {
  buffer += data;
  if (buffer.length > 400000) buffer = buffer.slice(-200000);
  const text = stripAnsi(buffer);
  // Confirmation prompts like "? ... (Y/n)" or "(y/N)"
  if (MODE === 'setup' && /\(Y\/n\)|\(y\/N\)/.test(text.slice(-300))) {
    const tail = text.slice(-300);
    if (!/answered-yes/.test(tail)) {
      console.log('[driver] confirmation prompt -> yes');
      child.write('y\r');
      buffer += 'answered-yes';
    }
  }
  if (MODE === 'setup' && /all credentials are set up|credentials are set up|successfully set up/i.test(text)) {
    console.log('[driver] success marker detected');
    finish(0);
    return;
  }
  clearTimeout(settleTimer);
  settleTimer = setTimeout(handleMenu, 400);
});

function finish(code) {
  if (finished) return;
  finished = true;
  console.log('----- eas credentials output (cleaned) -----');
  console.log(stripAnsi(buffer));
  console.log('----- end output -----');
  try { child.write('\x03'); } catch (e) {}
  setTimeout(() => process.exit(code), 500);
}

child.onExit(({ exitCode }) => {
  console.log('[driver] eas exited with code', exitCode);
  finish(exitCode === 0 ? 0 : 1);
});

setTimeout(() => {
  console.log('[driver] timeout reached');
  finish(MODE === 'observe' ? 0 : 1);
}, TIMEOUT_MS);
