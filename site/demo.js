const buttons = document.querySelectorAll('.modes button');
const [speech, result] = document.querySelectorAll('.example p');
const examples = [
  [speech.textContent, result.textContent],
  ['今日やることは、見積書の確認と、資料の修正と、あとチームへの共有', '・見積書の確認\n・資料の修正\n・チームへの共有'],
  ['明日の会議は午後3時に変更をお願いします', 'Could we move tomorrow’s meeting to 3 PM?'],
];
buttons.forEach((button, index) => {
  button.addEventListener('click', () => {
    buttons.forEach(item => item.setAttribute('aria-pressed', item === button));
    [speech.textContent, result.textContent] = examples[index];
    result.lang = index === 2 ? 'en' : 'ja';
  });
});

const sound = document.querySelector('.sound');
for (const height of [4,7,12,6,15,25,11,20,29,19,9,15,6,11,18,24,14,28,21,8,16,11,5,8,4]) {
  const bar = document.createElement('i');
  bar.style.height = `${height}px`;
  sound.append(bar);
}

const canvas = document.querySelector('canvas');
const context = canvas.getContext('2d');
function drawWaves() {
  const width = canvas.clientWidth;
  const height = canvas.clientHeight;
  const scale = Math.min(devicePixelRatio, 2);
  canvas.width = width * scale;
  canvas.height = height * scale;
  context.scale(scale * width / 1440, scale * height / 480);
  context.lineWidth = 1.15;
  for (let line = 0; line < 84; line++) {
    const phase = line / 83;
    context.strokeStyle = `hsla(${190 + phase * 47}, 100%, 63%, .34)`;
    context.beginPath();
    context.moveTo(0, 122 + phase * 187);
    context.bezierCurveTo(178, 500 - phase * 520, 245, 6 + phase * 280, 490, 224 + phase * 82);
    context.bezierCurveTo(860, 450, 900, 228 - phase * 220, 1020, 235);
    context.bezierCurveTo(1260, 249 + phase * 440, 1280, -100 + phase * 330, 1440, 200 - phase * 72);
    context.stroke();
  }
}
new ResizeObserver(drawWaves).observe(canvas);
