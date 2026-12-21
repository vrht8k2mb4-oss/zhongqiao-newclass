const tabs = document.querySelectorAll('.tabs button');
const panels = document.querySelectorAll('.panel');
tabs.forEach((button, index) => {
  button.addEventListener('click', () => {
    tabs.forEach((tab, i) => {
      tab.setAttribute('aria-pressed', i === index ? 'true' : 'false');
      panels[i].hidden = i !== index;
    });
  });
});

const dialog = document.querySelector('dialog');
document.querySelector('.scan').addEventListener('click', () => dialog.showModal());
dialog.addEventListener('click', event => {
  if (event.target !== dialog) return;
  const rect = dialog.getBoundingClientRect();
  if (event.clientX < rect.left || event.clientX > rect.right ||
      event.clientY < rect.top || event.clientY > rect.bottom) dialog.close();
});

function element(tag, text) {
  const node = document.createElement(tag);
  if (text !== undefined) node.textContent = text;
  return node;
}

function featureCard({ icon, title, text }) {
  const card = element('article');
  const svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
  const use = document.createElementNS(svg.namespaceURI, 'use');
  const id = ['cal', 'week', 'book', 'school', 'tune', 'clock'].includes(icon) ? icon : 'cal';
  use.setAttribute('href', `#${id}`);
  svg.append(use);
  card.append(svg, element('h3', title), element('p', text));
  return card;
}

function releaseItem(platform, release) {
  const item = element('article');
  item.className = 'release-item';
  const date = new Intl.DateTimeFormat('zh-CN', { timeZone: 'Asia/Shanghai' })
    .format(new Date(release.publishedAt));
  const heading = element('p', `${platform} v${release.versionName} · ${date}`);
  heading.className = 'release-date';
  const notes = release.notes.replace(/^#{1,6}\s+/gm, '').trim();
  item.append(heading, element('p', notes.length > 160 ? `${notes.slice(0, 160)}…` : notes));
  if (notes.length > 160) {
    const details = element('details');
    details.append(element('summary', '完整更新说明'), element('p', notes));
    item.append(details);
  }
  return item;
}

function renderDownloads(downloads) {
  const stats = document.querySelector('#download-stats');
  if (!stats) return;
  const platforms = ['android', 'ios'];
  const fields = ['total', 'current'];
  stats.hidden = !platforms.every(platform => fields.every(field => {
    const count = downloads?.[platform]?.[field];
    return Number.isSafeInteger(count) && count >= 0;
  }));
  if (stats.hidden) return;
  const format = new Intl.NumberFormat('zh-CN');
  for (const platform of platforms) {
    for (const field of fields) {
      document.querySelector(`#${platform}-${field}`).textContent = `${format.format(downloads[platform][field])} 次`;
    }
  }
}

function applySite({ schema, content, android, ios, downloads }) {
  if (schema !== 1 || !android.assets.some(asset => asset.name === 'newclass.apk')) return;
  const versions = [releaseItem('Android', android)];
  const links = [];
  if (ios && ios.assets.some(asset => asset.name === 'newclass-unsigned.ipa')) {
    versions.push(releaseItem('iOS', ios));
    for (const [name, label] of [['newclass-unsigned.ipa', '标准版'], ['newclass-extended-unsigned.ipa', '增强版']]) {
      if (!ios.assets.some(asset => asset.name === name)) continue;
      const link = element('a', `下载${label} IPA ↗`);
      link.href = `https://github.com/adnogpu/newclass/releases/download/ios-unsigned/${name}`;
      links.push(link);
    }
  }
  const cards = content.features.map(featureCard);
  const faq = content.faq.map(({ question, answer }) => {
    const entry = element('details');
    entry.append(element('summary', question), element('p', answer));
    return entry;
  });
  document.querySelector('.intro').textContent = content.intro;
  document.querySelector('#features h2').textContent = content.featureTitle;
  document.querySelector('.cards').replaceChildren(...cards);
  document.querySelector('#faq').replaceChildren(document.querySelector('#faq h2'), ...faq);
  document.querySelector('#versions').replaceChildren(...versions);
  document.querySelector('#apk-version').textContent = `v${android.versionName}`;
  document.querySelector('.ios-links').replaceChildren(...links);
  document.querySelector('#extended-note').hidden = links.length < 2;
  document.querySelector('#ipa-version').textContent = links.length ? `v${ios.versionName}` : '';
  document.querySelector('.ios').hidden = !links.length;
  renderDownloads(downloads);
}

fetch('/api/site', { redirect: 'error' })
  .then(response => response.ok ? response.json() : null)
  .then(data => { if (data) applySite(data); })
  .catch(() => { /* Keep the bundled copy, stable Android links and QR code. */ });
