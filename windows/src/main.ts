import './style.css';
import { isTauri, invoke } from '@tauri-apps/api/core';
import { getCurrentWindow } from '@tauri-apps/api/window';
import { listen } from '@tauri-apps/api/event';
import { Menu, type MenuOptions } from '@tauri-apps/api/menu';
import { loadRunGif } from './gif';
import { moods, modes, pets, availableMoods, restore, RUN_RATE, type Mood, type Mode, type Pet } from './model';
const native = isTauri();
const sprite = document.querySelector<HTMLDivElement>('#sprite')!;
const canvas = document.querySelector<HTMLCanvasElement>('canvas')!;
const img = document.querySelector<HTMLImageElement>('img')!;
const caption = document.querySelector<HTMLDivElement>('#caption')!;
const status = document.querySelector<HTMLDivElement>('#status')!;
const previewMenu = document.querySelector<HTMLDivElement>('#preview-menu')!;
let { pet, mode } = restore(localStorage.getItem('cozypet.preferences'));
let mood: Mood = 'idle', right = false, runStart = 0, generation = 0;
let runGif: Awaited<ReturnType<typeof loadRunGif>> | undefined;
let runPromise: ReturnType<typeof loadRunGif> | undefined;
let menuOpen = false;
sprite.tabIndex = 0;
sprite.addEventListener('keydown', e => {
  if (e.altKey || e.ctrlKey || e.metaKey || e.shiftKey || !['ArrowUp','ArrowDown'].includes(e.key)) return;
  e.preventDefault();
  const options = availableMoods(pet);
  const index = (options.indexOf(mood) + (e.key === 'ArrowDown' ? 1 : -1) + options.length) % options.length;
  void selectMood(options[index]).catch(report);
});
function report(error: unknown) { status.textContent = String(error); status.hidden = false; }
function save() { localStorage.setItem('cozypet.preferences', JSON.stringify({pet, mode})); }
function update() {
  sprite.classList.toggle('running', mood === 'run');
  sprite.classList.toggle('right', mood === 'run' && right);
  document.body.classList.toggle('mini', mode === 'mini');
  caption.textContent = pets[pet]; sprite.setAttribute('aria-label', `${pets[pet]} · ${moods[mood]}，按住拖动，右键切换表情`);
  canvas.hidden = mood !== 'run'; img.hidden = mood === 'run';
  if (mood !== 'run') img.src = `/pets/${pet}-${mood}.gif`;
}
async function selectMood(next: Mood) {
  const ticket = ++generation;
  if (native) await invoke('set_running', {running:false});
  if (ticket !== generation) return;
  status.hidden = true;
  if (next === 'run') {
    try {
      runPromise ??= loadRunGif('/pets/doro-action-run-left.gif');
      runGif = await runPromise;
      if (ticket !== generation) return;
      right = false; runStart = performance.now();
    } catch (error) { runPromise = undefined; report(error); return; }
  }
  mood = next; update();
  if (native && mood === 'run') await invoke('set_running', {running:true});
}
async function selectPet(next: Pet) { pet = next; save(); await selectMood('idle'); }
async function setMode(next: Mode) {
  if (native) await invoke('display_mode', {mode:next});
  mode = next; update(); save();
  if (!native && mode === 'hidden') { mode = 'full'; update(); report('桌面版可从系统托盘重新显示桌宠'); }
}
function items(): NonNullable<MenuOptions['items']> {
  return [
    { text:'切换表情', items: availableMoods(pet).map(value => ({id:`mood-${value}`, text:moods[value], checked:mood===value, action:() => { void selectMood(value).catch(report); }})) },
    { text:'切换宠物', items:(Object.keys(pets) as Pet[]).map(value => ({id:`pet-${value}`, text:pets[value], checked:pet===value, action:() => { void selectPet(value).catch(report); }})) },
    { item:'Separator' },
    ...(Object.keys(modes) as Mode[]).filter(value => value !== mode).map(value => ({id:`mode-${value}`, text:modes[value], action:() => { void setMode(value).catch(report); }}))
  ];
}
async function showMenu() {
  if (menuOpen) return; menuOpen = true;
  if (native) {
    let menu: Menu | undefined;
    try { await invoke('pause_movement', {paused:true}); menu = await Menu.new({items:items()}); await menu.popup(); }
    finally { await menu?.close(); await invoke('pause_movement', {paused:false}); menuOpen = false; }
  } else {
    previewMenu.replaceChildren();
    for (const m of availableMoods(pet)) {
      const button = document.createElement('button'); button.textContent = `${mood===m?'✓ ':''}${moods[m]}`;
      button.onclick = () => { previewMenu.hidden = true; menuOpen = false; void selectMood(m).catch(report); };
      previewMenu.append(button);
    }
    previewMenu.hidden = false;
  }
}
document.addEventListener('contextmenu', e => {e.preventDefault(); void showMenu().catch(report);});
sprite.addEventListener('pointerdown', async e => {
  if (e.button !== 0) return;
  sprite.focus({preventScroll:true});
  if (!native) return;
  try { await invoke('pause_movement', {paused:true}); await getCurrentWindow().startDragging(); }
  catch(error) { report(error); }
  finally { await invoke('pause_movement', {paused:false}); }
});
sprite.addEventListener('dblclick', () => { void setMode(mode==='mini'?'full':'mini').catch(report); });
img.addEventListener('error', () => { report('表情素材加载失败，请重新安装 CozyPet'); });
function animate(now: number) {
  if (mood === 'run' && runGif) {
    runGif.draw(canvas, now-runStart, RUN_RATE);
    if (!native) { right = Math.floor((now-runStart)/5000)%2 === 1; sprite.classList.toggle('right',right); }
  }
  requestAnimationFrame(animate);
}
async function start() {
  if (native) {
    await listen<boolean>('run-direction', event => {right = event.payload; sprite.classList.toggle('right', mood==='run'&&right);});
    await listen('show-pet', () => { void setMode('full').catch(report); });
    await listen<string>('pet-error', event => report(event.payload));
  } else { document.body.classList.add('preview'); }
  update(); await setMode(mode); requestAnimationFrame(animate);
}
void start().catch(async error => {
  report(error);
  if (native) await getCurrentWindow().show().catch(() => {});
});
