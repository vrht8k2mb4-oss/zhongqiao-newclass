const decimal = new Intl.NumberFormat('zh-CN', { maximumFractionDigits: 2 });

function duration(value) {
  const seconds = Math.round(value);
  const hours = Math.floor(seconds / 3600);
  const minutes = Math.floor(seconds / 60) % 60;
  return `${hours ? `${decimal.format(hours)} 小时 ` : ''}${hours || minutes ? `${minutes} 分 ` : ''}${seconds % 60} 秒`;
}

function average(total, count) {
  return count ? duration(total / count) : '—';
}

function period(days, length) {
  const rows = days.slice(0, length);
  const active = rows.reduce((sum, day) => sum + day.active, 0);
  const seconds = rows.reduce((sum, day) => sum + day.seconds, 0);
  const today = length === 1;
  return `<section>
    <h2>${today ? '今日' : `近 ${length} 天`}</h2>
    <p class="number">${decimal.format(active / length)}</p>
    <p>${today ? '活跃安装数' : '日均活跃安装数'}</p>
    <dl>
      <div><dt>活跃安装日</dt><dd>${decimal.format(active)}</dd></div>
      <div><dt>每安装日平均时长</dt><dd>${average(seconds, active)}</dd></div>
      <div><dt>日均前台总时长</dt><dd>${duration(seconds / length)}</dd></div>
      <div><dt>前台总时长</dt><dd>${duration(seconds)}</dd></div>
    </dl>
  </section>`;
}

export function dashboard(days, cleanup) {
  const peak = Math.max(1, ...days.map(day => day.active));
  const notice = cleanup === 'failed' ? '本次归档清理未完成，下次访问时将重试。' :
    cleanup === 'pending' ? '过期明细正在分批清理，后续上报或刷新将继续处理。' : '';
  return `<!doctype html>
<html lang="zh-CN">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>使用统计 · NewClass</title>
  <link rel="stylesheet" href="/admin/usage.css">
</head>
<body><main>
  <header>
    <div><p>NewClass · 管理员</p><h1>使用统计</h1></div>
    <p>北京时间 ${days[0].day}　<a href="/admin/usage">刷新</a></p>
  </header>
  ${notice ? `<p role="status">${notice}</p>` : ''}
  <div class="periods">${[1, 7, 30].map(n => period(days, n)).join('')}</div>
  <aside>
    <strong>统计的是匿名安装活动，无法推算实名用户数或跨日独立安装数。</strong>
    <p>同一天的随机标识只计一次，取上报的最大累计前台秒数。即使时长为零，也计为一个活跃安装日。标识每天更换，同一安装活跃两天会计为两个安装日。</p>
    <p>统计区间均含今天。日均值按自然天数计算，无上报的日期按零计入。每安装日平均时长为前台总时长除以活跃安装日。时长四舍五入到秒，近期数据可能因补发而变化。</p>
  </aside>
  <section class="history">
    <h2>每日记录</h2>
    <div class="scroll" tabindex="0" role="region" aria-label="近 30 天每日使用统计">
      <table>
        <thead><tr><th scope="col">日期</th><th scope="col">活跃安装数</th><th scope="col">每安装平均时长</th><th scope="col">前台总时长</th></tr></thead>
        <tbody>${days.map(({ day, active, seconds }) => `<tr>
          <th scope="row">${day}</th>
          <td><progress aria-hidden="true" value="${active}" max="${peak}"></progress>${decimal.format(active)}</td>
          <td>${average(seconds, active)}</td><td>${duration(seconds)}</td>
        </tr>`).join('')}</tbody>
      </table>
    </div>
  </section>
</main></body>
</html>`;
}
