// Draws AniNext's app icons in every color and writes them to App/Assets.xcassets.
//   node Tools/AppIcons/make.cjs            all colored icons, their previews and project.yml's list
//   node Tools/AppIcons/make.cjs sheet.png  only one picture of all of them
// The five originals (AppIcon, IconTurningPage, …) are pictures of their own and aren't touched.
const fs = require('fs'), path = require('path');
const root = path.join(__dirname, '../..'), assets = path.join(root, 'App/Assets.xcassets');

// back: background, ink: the books, mark: the page or book that stands out, second: a page behind it, shelf: books in the background
const colors = {
  Cream: { back: '#f7f2ea', ink: '#17171c', mark: '#ff5747', second: '#ffb59a', shelf: ['#e3dacb', '#ebe3d6', '#d9cfbe'] },
  Red: { back: '#ff5747', ink: '#ffffff', mark: '#17171c', second: '#ffc9bb', shelf: ['#e5453a', '#ef4d40', '#d93d33'] },
  Yellow: { back: '#ffd23f', ink: '#17171c', mark: '#ff5747', second: '#fff3cf', shelf: ['#eebb1f', '#f6c62e', '#e3b016'] },
  Green: { back: '#17403a', ink: '#f6ead4', mark: '#ff7a55', second: '#ffc3a6', shelf: ['#23574f', '#1d4b44', '#2b665d'] },
  Blue: { back: '#1f1c44', ink: '#f7f1e7', mark: '#ff5a49', second: '#ffb48f', shelf: ['#3d3878', '#332e68', '#4a448c'] },
  Black: { back: '#121215', ink: '#f3eee6', mark: '#ff5747', second: '#ffb59a', shelf: ['#2b2b31', '#222227', '#34343b'] },
};
// iOS puts its own color over this one.
const tinted = { back: '#1b1b1e', ink: '#a0a0a8', mark: '#ffffff', second: '#6c6c74', shelf: ['#3a3a40', '#303036', '#44444b'] };

const fill = (d, c, w = 36) => `<path d="${d}" fill="${c}" stroke="${c}" stroke-width="${w}" stroke-linejoin="round"/>`;
const mirrored = s => `<g transform="translate(1024 0) scale(-1 1)">${s}</g>`;
const half = 'M496 396C420 334 312 312 200 322V748C312 738 420 758 496 814Z';
const book = c => fill(half, c) + mirrored(fill(half, c));
const spine = (x, w, c, y = 212, h = 600, r = 30) => `<rect x="${x}" y="${y}" width="${w}" height="${h}" rx="${r}" fill="${c}"/>`;
const leaning = c => fill('M372 232H484L652 792H540Z', c, 40);
const designs = {
  Bookshelf: p => spine(-60, 96, p.shelf[0], 250, 900, 24) + spine(64, 112, p.shelf[1], 330, 900, 24) + spine(848, 112, p.shelf[2], 290, 900, 24)
    + spine(988, 96, p.shelf[0], 210, 900, 24) + spine(204, 136, p.ink, 196, 900, 26) + spine(684, 136, p.ink, 196, 900, 26) + fill('M388 216H486L656 1060H558Z', p.mark, 40),
  TurningPage: p => { const page = 'M512 812C540 676 622 574 752 516V196C618 252 538 346 512 440Z'; return book(p.ink) + fill(page, p.back, 104) + fill(page, p.mark); },
  TwoPages: p => {
    const behind = 'M512 812C554 706 636 634 748 610V262C634 288 548 362 512 470Z', front = 'M512 812C520 664 560 548 644 464V138C556 226 516 336 512 452Z';
    return book(p.ink) + fill(behind, p.back, 96) + fill(behind, p.second) + fill(front, p.back, 96) + fill(front, p.mark);
  },
  Books: p => spine(172, 150, p.ink) + spine(702, 150, p.ink) + leaning(p.mark),
  Volumes: p => {
    const x = y => 352 + 168 * (y - 212) / 600, band = y => `<path d="M${x(y) - 14} ${y}H${x(y) + 166}L${x(y + 34) + 166} ${y + 34}H${x(y + 34) - 14}Z" fill="${p.back}"/>`
      + [172, 702].map(left => `<rect x="${left - 2}" y="${y}" width="154" height="34" fill="${p.back}"/>`).join('');
    return designs.Books(p) + band(316) + band(674);
  },
};
const draw = (design, p) => `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024"><rect width="1024" height="1024" fill="${p.back}"/>${designs[design](p)}</svg>`;

(async () => {
  const browser = await require('playwright').chromium.launch(), page = await browser.newPage();
  if (process.argv[2]) {
    const cell = s => `<div style="width:150px;height:150px;border-radius:34px;overflow:hidden">${s}</div>`;
    await page.setViewportSize({ width: 1120, height: 900 });
    await page.setContent(`<style>body{margin:0;background:#2b2b30}svg{display:block;width:100%;height:100%}</style><div style="display:grid;grid-template-columns:repeat(6,150px);gap:20px 24px;padding:40px">${
      Object.keys(designs).map(d => Object.values(colors).map(p => cell(draw(d, p))).join('')).join('')}</div>`);
    await page.screenshot({ path: process.argv[2] });
  } else {
    const shoot = async (svg, file, size) => {
      await page.setViewportSize({ width: size, height: size });
      await page.setContent(`<style>body{margin:0}svg{display:block;width:${size}px;height:${size}px}</style>${svg}`);
      await page.screenshot({ path: file });
    };
    const info = { author: 'xcode', version: 1 }, write = (folder, images) => fs.writeFileSync(path.join(folder, 'Contents.json'), JSON.stringify({ images, info }, null, 2) + '\n');
    const names = [];
    for (const design of Object.keys(designs)) for (const [color, p] of Object.entries(colors)) {
      const name = `Icon${design}${color}`, set = path.join(assets, name + '.appiconset'), preview = path.join(assets, name + 'Preview.imageset');
      names.push(name); fs.mkdirSync(set, { recursive: true }); fs.mkdirSync(preview, { recursive: true });
      await shoot(draw(design, p), path.join(set, name + '.png'), 1024);
      await shoot(draw(design, tinted), path.join(set, name + '-tinted.png'), 1024);
      await shoot(draw(design, p), path.join(preview, 'preview.png'), 240);
      const image = (filename, value) => ({ ...(value ? { appearances: [{ appearance: 'luminosity', value }] } : {}), filename, idiom: 'universal', platform: 'ios', size: '1024x1024' });
      // The same picture for a dark home screen: a chosen color stays.
      write(set, [image(name + '.png'), image(name + '.png', 'dark'), image(name + '-tinted.png', 'tinted')]);
      write(preview, [{ filename: 'preview.png', idiom: 'universal' }]);
    }
    const project = path.join(root, 'project.yml'), originals = ['IconTurningPage', 'IconTwoPages', 'IconBooks', 'IconVolumes'];
    fs.writeFileSync(project, fs.readFileSync(project, 'utf8').replace(/(ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES: ).*/, '$1' + [...originals, ...names].join(' ')));
  }
  await browser.close();
})();
