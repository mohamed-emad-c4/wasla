// Screens for design/ui-v3, drawn from data so the same screen can be tried with ordinary,
// worst-case and empty data. All names, numbers and files are made up.
(() => {
const P = {
  house:'M4 11 12 4l8 7M6 10v10h12V10', folder:'M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z',
  photo:'M4 5h16v14H4zM4 16l5-5 4 4 3-3 4 4M15 9h.01', msg:'M21 11.5a8.5 7.5 0 0 1-12.6 6.6L4 20l1.4-3.8A7.5 7.5 0 1 1 21 11.5z',
  phone:'M5 4h4l2 5-3 2a12 12 0 0 0 5 5l2-3 5 2v4a2 2 0 0 1-2 2A16 16 0 0 1 3 6a2 2 0 0 1 2-2z',
  person:'M12 12a4 4 0 1 0 0-8 4 4 0 0 0 0 8zM4 21a8 8 0 0 1 16 0', apps:'M4 4h6v6H4zM14 4h6v6h-6zM4 14h6v6H4zM14 14h6v6h-6z',
  camera:'M3 8a2 2 0 0 1 2-2h2l2-2h6l2 2h2a2 2 0 0 1 2 2v9a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2zM12 16.5a3.5 3.5 0 1 0 0-7 3.5 3.5 0 0 0 0 7z',
  video:'M3 7h12v10H3zM15 11l6-4v10l-6-4', mic:'M12 3a3 3 0 0 0-3 3v6a3 3 0 0 0 6 0V6a3 3 0 0 0-3-3zM5 11a7 7 0 0 0 14 0M12 18v3',
  swap:'M4 8h15l-4-4M20 16H5l4 4', bell:'M6 16V11a6 6 0 0 1 12 0v5l2 2H4zM10 21h4', gear:'M12 15a3 3 0 1 0 0-6 3 3 0 0 0 0 6zM12 2v3M12 19v3M2 12h3M19 12h3M5 5l2 2M17 17l2 2M19 5l-2 2M7 17l-2 2',
  screen:'M4 6h11v9H4zM9 18h11V9', share:'M12 15V3m0 0L8 7m4-4 4 4M5 12v8h14v-8', ring:'M8 15V11a4 4 0 0 1 8 0v4l1 2H7zM3 9a9 9 0 0 1 3-5M21 9a9 9 0 0 0-3-5',
  search:'M11 18a7 7 0 1 0 0-14 7 7 0 0 0 0 14zM21 21l-5-5', refresh:'M20 5v5h-5M19.5 10a8 8 0 1 0 .5 4', down:'M12 4v12m0 0-5-5m5 5 5-5M5 20h14',
  up:'M12 20V8m0 0-5 5m5-5 5 5M5 4h14', edit:'M4 20h4L19 9l-4-4L4 16zM13 7l4 4', chev:'M9 6l6 6-6 6', back:'M15 6l-6 6 6 6', arrowL:'M19 12H5m0 0 6-6m-6 6 6 6',
  updown:'M8 10l4-4 4 4M8 14l4 4 4-4', x:'M6 6l12 12M18 6 6 18', check:'M5 12l5 5 9-10', plus:'M12 5v14M5 12h14', clock:'M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM12 7v5l3 2',
  compose:'M11 5H5v14h14v-6M9 15v-3l9-9 3 3-9 9z', send:'M12 19V5m0 0-6 6m6-6 6 6', link:'M10 14a4 4 0 0 0 6 0l3-3a4 4 0 0 0-6-6l-1 1M14 10a4 4 0 0 0-6 0l-3 3a4 4 0 0 0 6 6l1-1',
  disk:'M4 14h16v6H4zM4 14l3-9h10l3 9M17 17h.01', play:'M8 5l11 7-11 7z', pause:'M8 5v14M16 5v14', prev:'M18 6l-8 6 8 6zM6 6v12', next:'M6 6l8 6-8 6zM18 6v12',
  volD:'M4 9h4l5-4v14l-5-4H4zM17 12h4', volU:'M4 9h4l5-4v14l-5-4H4zM17 12h4M19 10v4', mute:'M4 9h4l5-4v14l-5-4H4zM17 9l5 6M22 9l-5 6',
  eject:'M12 5 5 14h14zM5 19h14', warn:'M12 4 2 20h20zM12 10v4M12 17h.01', info:'M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM12 11v6M12 7h.01', trash:'M5 7h14M9 7V4h6v3M7 7l1 13h8l1-13',
  wifiOff:'M3 3l18 18M8.5 16a5 5 0 0 1 7 0M5 12.5a10 10 0 0 1 5-2.7M19 12.5a10 10 0 0 0-3-2M12 20h.01', qr:'M4 4h6v6H4zM14 4h6v6h-6zM4 14h6v6H4zM14 14h2v2h-2zM18 18h2v2h-2z',
  scan:'M4 8V5a1 1 0 0 1 1-1h3M16 4h3a1 1 0 0 1 1 1v3M20 16v3a1 1 0 0 1-1 1h-3M8 20H5a1 1 0 0 1-1-1v-3M7 12h10', clip:'M8 5H6v16h12V5h-2M9 3h6v4H9z', sliders:'M4 7h10M18 7h2M4 17h4M12 17h8M16 4v6M10 14v6', lock:'M6 11h12v10H6zM8 11V8a4 4 0 0 1 8 0v3', battery:'M7 6h10v15H7zM10 3h4v3h-4z', laptop:'M5 5h14v11H5zM2 19h20', copyl:'M9 9h11v11H9zM5 15H4V4h11v1'
};
const I = n => `<svg class="i" viewBox="0 0 24 24" aria-hidden="true"><path d="${P[n]}"/></svg>`;
const E = s => String(s).replace(/[&<>"]/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[c]));
const B = s => `<bdi>${E(s)}</bdi>`;
// Text that fills its own line takes its direction from its first letter, so truncation cuts the end.
const autoDir = html => html.replace(/class="([^"]*\b(?:t1|clamp2)\b[^"]*)"/g, 'dir="auto" class="$1"');
const n = v => v.toLocaleString('en-US');
const plural = (v, one, many) => `${n(v)} ${v === 1 ? one : many || one + 's'}`;
const mid = (s, max) => s.length <= max ? s : s.slice(0, max - 23) + '…' + s.slice(-22);
const tint = s => ['#34a853','#e8710a','#1a73e8','#d93025','#0f9d8a','#8e5bd9','#5f6368','#b06000'][[...s].reduce((a, c) => a + c.codePointAt(0), 0) % 8];
const initial = s => { const c = [...s.trim()][0] || ''; return /\p{L}/u.test(c) ? c.toUpperCase() : I('person'); };

const appInitial = s => [...s.trim()][0].toUpperCase();

const demo = {
  phone:'Galaxy A16', mac:'MacBook Pro', battery:78, charging:false,
  media:{ title:'Morning Drive', sub:'Sample Artist · Spotify' },
  notes:[['WhatsApp','Design team','Sara: the files are in the shared folder','2m',true],['Gmail','Your receipt','Thanks for your order. Total 240.00 EGP','26m'],['Calendar','Stand-up','10:00 – 10:15','55m']],
  transfers:[['holiday-video.mp4','412 MB of 734 MB · From phone',56],['presentation-final.key','48.2 MB · Sent to phone',100]],
  files:[['Invoices',1,'20 Dec 2026','—'],['Trip to Alexandria',1,'14 Dec 2026','—'],['backup.zip',0,'3 Dec 2026','812 MB'],['boarding-pass.pdf',0,'22 Dec 2026','184 KB'],['contract-draft-v3.docx',0,'21 Dec 2026','92 KB'],['IMG_20261220_184512.jpg',0,'20 Dec 2026','3.5 MB'],['meeting-notes.txt',0,'19 Dec 2026','4 KB'],['song.mp3',0,'11 Dec 2026','7.8 MB']],
  path:['Internal storage','Download'], photos:14, selected:2,
  threads:[['Sara Ahmed','See you at 7 then','6:52 PM',2],['Omar','Sent you the address','2:04 PM',0],['BANK','Your statement is ready','Yesterday',0]],
  chat:[[0,'Are we still on for tonight?'],[1,'Yes, 7 works. I will bring the drawings.'],[0,'See you at 7 then']], scheduled:1,
  calls:[['Sara Ahmed','+20 100 000 0001','Incoming · 3m 35s','6:24 PM',0],['Omar','+20 100 000 0002','Missed','3:54 PM',1],['','+20 100 000 0003','Outgoing · 1m 3s','Yesterday',0],['Dr. Hany','+20 100 000 0004','Outgoing · 6m 42s','Monday',0]],
  contacts:['Hany Youssef','Mona Adel','Omar','Sara Ahmed','Youssef Nabil'],
  contact:{ name:'Omar', numbers:[['Mobile','+20 100 000 0002'],['Work','02 0000 0000']] },
  apps:['Calendar','Chrome','Clock','Gmail','Instagram','Maps','Notes','Spotify','Telegram','WhatsApp','Camera','Files','Gallery','Settings'],
  replies:['On my way.',"I'll call you back.","I can't talk now.",'OK, thank you.'],
  error:'', notifCount:3
};
const long = 'Quarterly financial report – Alexandria office (final, reviewed by accounting) v12 FINAL-2.xlsx';
const worst = {
  phone:'Galaxy A16 5G (work and personal, second SIM)', mac:'Bartholomew’s 16-inch MacBook Pro', battery:4, charging:true,
  media:{ title:'Symphony No. 9 in D minor, Op. 125 “Choral”: IV. Presto – Allegro assai', sub:'Berliner Philharmoniker, Rundfunkchor Berlin · YouTube Music' },
  notes:[['WhatsApp Business','مجموعة سكان العمارة ١٤ شارع النصر','الأسانسير هيتصلح يوم الخميس إن شاء الله، برجاء دفع المصاريف قبل الميعاد','now',true],['Microsoft Authenticator','Approve sign-in request for bartholomew.fitzgerald@northwind-industries-holdings.example.com','','1m'],['X','1','K','9d']],
  transfers:[[long,'1.98 GB of 4.02 GB · From phone · Waiting for phone',49],['VID_20261223_235959_HDR_STABILIZED_000412.mp4','Failed: Not enough disk space',3]],
  files:[['WhatsApp Business Documents Sent And Received 2024–2026',1,'2 Sep 2024','—'],['صور رحلة إسكندرية الصيف اللي فات',1,'14 Dec 2026','—'],[long,0,'3 Dec 2026','1.02 GB'],[long.replace('v12','v13'),0,'22 Dec 2026','1.02 GB'],['.nomedia',0,'21 Dec 2026','0 bytes'],['a',0,'1 Jan 1970','1 byte'],['bartholomew.fitzgerald@northwind-industries-holdings.example.com.vcf',0,'19 Dec 2026','4 KB'],['فاتورة الكهربا - ديسمبر.pdf',0,'11 Dec 2026','7.8 MB']],
  path:['Internal storage','Android','media','com.whatsapp.w4b','WhatsApp Business','Media','WhatsApp Business Documents','Sent'], photos:5000, selected:1284,
  threads:[['عبدالرحمن محمد عبدالعظيم السيد – شركة النور للمقاولات','تمام يا هندسة، هبعتلك العقد النهائي بكرة الصبح إن شاء الله','Wednesday',128],['+20 100 000 0009','https://example.com/track/EG-4420019937-ALEXANDRIA-EXPRESS','12/11/25',0],['J','👍','6:52 PM',1]],
  chat:[[0,'أيوه يا محمد، بالنسبة للمعاد بتاع بكرة: ممكن نخليه الساعة ٧ بدل ٥؟ عشان عندي ميتنج مع العميل هيطول شوية.'],[0,'https://example.com/documents/2026/12/contracts/final/revision-12/signed-copy-for-the-accounting-department.pdf'],[1,'👍']], scheduled:50,
  calls:[['عبدالرحمن محمد عبدالعظيم السيد – شركة النور للمقاولات','+20 100 000 0009','Missed','6:24 PM',1],['','','Incoming · 4h 12m 9s','3:54 PM',0],['J','19011','Outgoing','12/11/25',0],['Aleksandra Wiśniewska-Kowalczyk','+48 000 000 000','Rejected','Monday',0]],
  contacts:['Aleksandra Wiśniewska-Kowalczyk','J','عبدالرحمن محمد عبدالعظيم السيد – شركة النور','🌸 Mama','+20 100 000 0009'],
  contact:{ name:'عبدالرحمن محمد عبدالعظيم السيد – شركة النور للمقاولات', numbers:[['Work mobile (second line, do not call after 9 PM)','+20 100 000 0009'],['','02 0000 0000'],['Fax','+20 3 000 0000']] },
  apps:['Microsoft Authenticator','تطبيق البنك الأهلي المصري','X','Samsung Global Goals','Google Play Services for AR','1Password','Home','InstaPay Egypt','Adobe Acrobat Reader: Edit PDF','WhatsApp Business','Zoom Workplace','Ana Vodafone','My WE','S'],
  replies:['On my way.','معلش أنا في اجتماع دلوقتي ومش هعرف أرد، هكلمك أول ما أخلص إن شاء الله.','K'],
  error:'The phone did not confirm. Check on the phone before sending again.', notifCount:1284
};
const empty = { phone:'Galaxy A16', mac:'MacBook Pro', battery:null, charging:false, media:null, notes:[], transfers:[], files:[], path:['Internal storage','Download'], photos:0, selected:0, threads:[], chat:[], scheduled:0, calls:[], contacts:[], contact:null, apps:[], replies:[], error:'', notifCount:0 };
const data = { demo, worst, empty };

const nothing = (icon, title, text) => `<div class="empty">${I(icon)}<b>${title}</b><span>${text}</span></div>`;

/* ---------- Mac ---------- */
const side = (d, on) => {
  const item = (id, icon, label, badge) => `<div class="sitem${on === id ? ' on' : ''}">${I(icon)}<span class="grow t1">${label}</span>${badge ? `<span class="badge">${badge}</span>` : ''}</div>`;
  const unread = d.threads.reduce((a, t) => a + t[3], 0);
  const cap = v => v > 99 ? '99+' : v || '';
  return `<div class="side"><div class="lights"><b></b><b></b><b></b></div>
    ${item('home','house','Overview')}${item('notes','bell','Notifications',cap(d.notifCount))}
    <div class="shead">Files</div>${item('files','folder','Phone Files')}${item('photos','photo','Photos')}${item('transfers','swap','Transfers', d.transfers.length ? '1' : '')}
    <div class="shead">Communication</div>${item('messages','msg','Messages',cap(unread))}${item('calls','phone','Calls')}${item('contacts','person','Contacts')}
    <div class="shead">Use the Phone</div>${item('apps','apps','Apps')}${item('camera','camera','Camera')}${item('mic','mic','Microphone')}
    <div class="device"><div class="grow"><div class="t1" style="font-weight:600">${B(d.phone)}</div><div class="sub t1"><i class="dot"></i>Connected${d.battery == null ? '' : ` · ${d.battery}%${d.charging ? ', charging' : ''}`}</div></div></div></div>`;
};
const glass = (inner, cls = '') => `<div class="glass ${cls}">${inner}</div>`;
const tb = (icon, label = '', cls = '') => `<span class="tb ${cls}" title="${label}">${icon ? I(icon) : ''}${/prom|seg|text/.test(cls) ? label : ''}</span>`;
const searchBox = label => glass(I('search') + `<span class="t1">${label}</span>`, 'search');
const mac = (d, on, title, sub, tools, body, flush) => `<div class="mac">${side(d, on)}<div class="main"><div class="tbar"><div class="title"><h4 class="t1">${title}</h4>${sub ? `<div class="sub t1">${sub}</div>` : ''}</div>${tools}</div><div class="body${flush ? ' flush' : ''}">${body}</div></div></div>`;
const row = (main, sub, end = '', lead = '') => `<div class="row">${lead}<div class="grow"><div class="clamp2">${main}</div>${sub ? `<div class="sub clamp2">${sub}</div>` : ''}</div>${end}</div>`;
const appTile = a => `<span class="tile" style="background:${tint(a)}">${appInitial(a)}</span>`;
const fileIcon = f => `<span class="fileicon">${E((f.includes('.') ? f.split('.').pop() : '').slice(0, 4).toUpperCase())}</span>`;
const transferRow = t => row(`<span title="${E(t[0])}">${E(mid(t[0], 52))}</span>` + (t[2] < 100 ? `<div class="bar"><i style="width:${t[2]}%"></i></div>` : ''), `<span class="${t[1].startsWith('Failed') ? '' : 'num'}" ${t[1].startsWith('Failed') ? 'style="color:var(--red)"' : ''}>${t[1]}</span>`, `<span class="btn icon">${I(t[2] < 100 && !t[1].startsWith('Failed') ? 'x' : 'search')}</span>`, fileIcon(t[0]));
const noteRow = (m, reply) => row(`<b>${E(m[1])}</b>`, (m[2] ? E(m[2]) : '') , `<span class="sub">${m[3]}</span>`, appTile(m[0])) + (reply && m[4] ? `<div class="row" style="padding-left:38px">${`<span class="round">${I('msg')}</span><span class="field">Reply to ${B(m[0])}</span><span class="round">${I('send')}</span>`}</div>` : '');

const screens = {
  home: d => mac(d, 'home', 'Overview', '', glass(tb('screen','Show Phone Screen','text prom')) , `<div class="form">
    <div class="grp">${row(`<span style="font-size:17px;font-weight:700">${B(d.phone)}</span>`, `<i class="dot"></i>Connected over Wi-Fi, encrypted${d.battery == null ? '' : ` · Battery ${d.battery}%${d.charging ? ', charging' : ''}`}`, `<span class="btn">${I('ring')}Ring</span><span class="btn">${I('share')}Send Files…</span>`)}
      ${row('Open phone storage in Finder', 'Deleted or replaced files move to “Wasla Trash” on the phone.', '<span class="btn">Open</span>')}
      ${row('Send the browser page to the phone', 'Or the link you copied', '<span class="btn">Send</span>')}</div>
    <div class="gh">Now Playing</div><div class="grp">${d.media ? row(B(d.media.title), B(d.media.sub), ['prev','pause','next','volD','volU'].map(i => `<span class="btn icon">${I(i)}</span>`).join('')) : row('<span style="color:var(--text2)">Nothing is playing on the phone</span>')}</div>
    ${d.notes.length ? `<div class="gh">Notifications<a>Show All</a></div><div class="grp">${d.notes.slice(0, 3).map(m => noteRow(m)).join('')}</div>` : ''}
    ${d.transfers.length ? `<div class="gh">Transfers<a>Show All</a></div><div class="grp">${d.transfers.map(transferRow).join('')}</div>` : ''}
    <div class="foot">Drop files anywhere in this window to send them to Downloads on the phone.</div></div>`),

  files: d => mac(d, 'files', E(d.path.at(-1)), d.files.length ? plural(d.files.length, 'item') + (d.files.length === 8 && d.photos === 5000 ? ' · only the first 5,000 are shown' : '') : '',
    glass(tb('back','Enclosing Folder')) + glass(`<span class="tb">Go ${I('updown')}</span>`) + glass(tb('refresh','Refresh')+tb('up','Upload to Phone')+tb('edit','Edit','dis')+tb('down','Download')) + searchBox('Search'),
    `<div class="table"><div class="thead"><span>Name</span><span>Date Modified</span><span class="r">Size</span></div>${d.files.length ? d.files.map((f, i) => `<div class="tr${i === 3 ? ' sel' : ''}"><span>${f[1] ? `<span class="folder">${I('folder')}</span>` : I('copyl')}<span style="min-width:0;overflow:hidden;white-space:nowrap" title="${E(f[0])}">${E(mid(f[0], 62))}</span></span><span class="sub">${f[2]}</span><span class="sub r num">${f[3]}</span></div>`).join('') : nothing('folder','This folder is empty','Drop files here to upload them.')}
      <div class="pathbar">${d.path.length > 4 ? [E(d.path[0]), '…', ...d.path.slice(-2).map(E)].join(I('chev')) : d.path.map(E).join(I('chev'))}</div></div>`, true),

  photos: d => mac(d, 'photos', 'Photos', d.selected ? `${n(d.selected)} selected` : d.photos ? plural(d.photos, 'photo') : '',
    glass(tb('refresh','Refresh')) + glass(`<span class="tb">Original size ${I('updown')}</span>`) + glass(tb('down','Download', d.selected ? '' : 'dis')),
    d.photos ? `<div class="photos">${[['Today', 0, 6], ['Yesterday', 6, Math.min(d.photos, 1000) > 14 ? 30 : 14]].map(([t, a, z]) => `<div class="day">${t}</div><div class="grid">${Array.from({length: z - a}, (_, k) => { const i = a + k, h = (i * 67 + 200) % 360; return `<div class="ph${d.selected && (i === 1 || i === 2) ? ' sel' : ''}" style="background:linear-gradient(hsl(${h} 35% 72%) 55%,hsl(${h + 30} 30% 38%) 55%)"></div>`; }).join('')}</div>`).join('')}</div>` : nothing('photo','No Photos','Photos you take on the phone appear here.'), true),

  messages: d => mac(d, 'messages', 'Messages', d.scheduled ? plural(d.scheduled, 'scheduled message') : '', glass(tb('refresh','Refresh')) + glass(tb('compose','New Message')),
    d.threads.length ? `<div class="split"><div class="list">${d.scheduled ? `<div class="li">${`<span class="round" style="width:34px;height:34px">${I('clock')}</span><div class="grow"><b>Scheduled</b><div class="sub">${plural(d.scheduled, 'message')} waiting on the phone</div></div>`}${I('chev')}</div>` : ''}
      ${d.threads.map((t, i) => `<div class="li${i === 0 ? ' sel' : ''}">${t[3] && i ? '<i class="unread"></i>' : ''}<span class="avatar">${initial(t[0])}</span><div class="grow"><div style="display:flex;gap:6px"><b class="grow t1">${E(t[0])}</b><span class="sub">${t[2]}</span></div><div class="sub t1" dir="auto">${E(t[1])}</div></div></div>`).join('')}</div>
      <div class="detail"><div style="text-align:center;padding:0 0 8px;border-bottom:1px solid var(--sep)"><b class="clamp2">${E(d.threads[0][0])}</b></div>
      <div class="chat"><div class="stamp">Today 6:44 PM</div>${d.chat.map(m => `<div class="bub${m[0] ? ' out' : ''}" dir="auto">${E(m[1])}</div>`).join('')}</div>
      ${d.error ? `<div class="note err" style="margin:8px 0 0">${I('warn')}<span>${d.error}</span></div>` : ''}
      <div class="composer"><span class="round" title="Quick replies">${I('plus')}</span><span class="field">Text Message<span style="margin-left:auto">${I('clock')}</span></span><span class="round">${I('send')}</span></div></div></div>`
    : nothing('msg','No Messages','SMS conversations on your phone appear here.'), true),

  calls: d => mac(d, 'calls', 'Calls', '', glass(`<span class="tb seg on">All</span><span class="tb seg">Missed</span>`) + glass(tb('refresh','Refresh')),
    d.calls.length ? `<div class="form" style="max-width:680px"><div class="grp">${d.calls.map((c, i) => row(`<span style="${c[4] ? 'color:var(--red)' : ''};font-weight:600">${E(c[0] || c[1] || 'Unknown number')}</span>`, [c[2], c[0] && c[1] ? c[1] : ''].filter(Boolean).join(' · '), (i === 1 && c[1] ? `<span class="btn">${I('phone')}Call</span><span class="btn">${I('msg')}Message</span>` : '') + `<span class="sub" style="width:64px;text-align:right">${c[3]}</span>`, `<span class="avatar">${initial(c[0] || '#')}</span>`)).join('')}</div><div class="foot">Point at a call to see Call and Message. A call starts on the phone after you confirm it.</div></div>`
    : nothing('phone','No Calls','The phone’s call history appears here.')),

  contacts: d => mac(d, 'contacts', 'Contacts', '', searchBox('Name or number'),
    d.contacts.length ? `<div class="split"><div class="list">${d.contacts.map((c, i) => `<div class="li${i === 2 ? ' sel' : ''}"><span class="avatar" style="width:28px;height:28px">${initial(c)}</span><span class="grow t1">${E(c)}</span></div>`).join('')}</div>
      <div class="detail" style="align-items:center;padding-top:28px"><span class="avatar" style="width:76px;height:76px;font-size:32px">${initial(d.contact.name)}</span><h4 class="clamp2" style="font-size:20px;margin:10px 0 16px;text-align:center">${E(d.contact.name)}</h4>
      <div class="grp" style="width:100%;max-width:460px">${d.contact.numbers.map(x => row(`<span class="num">${x[1]}</span>`, x[0], `<span class="btn">${I('phone')}Call</span><span class="btn">${I('msg')}Message</span>`)).join('')}</div></div></div>`
    : nothing('person','No Contacts Found','Search by name or number.'), true),

  apps: d => mac(d, 'apps', 'Apps', d.apps.length ? 'Click an app to open it in its own window' : '', glass(tb('refresh','Refresh')) + searchBox('Search apps'),
    d.apps.length ? `<div class="apps">${d.apps.map((a, i) => `<div class="app" title="${E(a)}">${appTile(a)}<span class="t1">${E(a)}</span>${i === 3 ? '<i class="running"></i>' : ''}</div>`).join('')}</div>` : nothing('apps','No Apps Yet','Turn on Wireless debugging on the phone, then press Refresh.')),

  camera: d => cameraScreen(d, false), cameraOn: d => cameraScreen(d, true),

  mic: d => mac(d, 'mic', 'Microphone', 'Works with or without the camera', glass(tb('mic','Turn On','text prom')), `<div class="form">
    <div class="grp">${row('Phone microphone', 'Off', '<span class="sw"></span>')}${row('Turn off after', 'Wasla asks first, then turns it off if you do not answer.', `<span class="pop">1 minute ${I('updown')}</span>`)}${row('Play on this Mac', 'Use headphones, or you will hear an echo.', '<span class="sw"></span>')}</div>
    <div class="gh">Other Apps</div><div class="grp">${row('“Wasla” microphone', 'Pick it in Zoom or FaceTime. Removing it asks for this Mac’s password.', '<span class="btn">Remove…</span>')}</div></div>`),

  transfers: d => mac(d, 'transfers', 'Transfers', d.transfers.length ? '1 in progress' : 'Nothing in progress', glass(`<span class="tb seg on">Current</span><span class="tb seg">History</span>`) + glass(`<span class="tb text" style="padding:0 10px">Clear Finished</span>`),
    d.transfers.length ? `<div class="form" style="max-width:680px"><div class="grp">${d.transfers.map(transferRow).join('')}</div></div>` : nothing('swap','No Transfers','Drop files on this window or on the menu bar icon.')),

  notes: d => mac(d, 'notes', 'Notifications', d.notifCount ? plural(d.notifCount, 'notification') : '', '',
    d.notes.length ? `<div class="form" style="max-width:640px">${d.notes.map(m => `<div class="gh">${B(m[0])}<a style="color:var(--text2)">Dismiss</a></div><div class="grp">${noteRow(m, true)}</div>`).join('')}<div class="foot">Dismissing here also dismisses on the phone.</div></div>` : nothing('bell','No Notifications','New notifications from the phone appear here.')),

  disconnected: d => mac(d, 'files', 'Phone Files', '', glass(tb('refresh','Refresh','dis')), nothing('wifiOff','Phone Not Connected', `Put ${B(d.phone)} on the same Wi-Fi. Wasla reconnects on its own.`)),

  pairing: () => `<div class="mac"><div class="main"><div class="tbar"><div class="lights" style="padding:0"><b></b><b></b><b></b></div></div><div class="empty" style="gap:12px;padding-bottom:70px">
    <b style="font-size:26px">Pair Your Phone</b><span style="max-width:380px">Open Wasla on your phone, tap Scan QR Code, and point it at this code.</span><div class="qr">${qr()}</div><span class="sub">Both devices on the same Wi-Fi. Everything is encrypted and stays on your network.</span></div></div></div>`,

  settings: d => `<div class="back"><div class="prefs"><div class="lights" style="padding:12px 14px 2px"><b></b><b style="background:var(--ctl)"></b><b style="background:var(--ctl)"></b></div>
    <div class="tabs"><div class="tab on">${I('gear')}General</div><div class="tab">${I('phone')}Phone</div><div class="tab">${I('msg')}Quick Replies</div></div>
    <div style="padding:14px 22px 22px"><div class="grp">${row('Launch at login', '', '<span class="sw"></span>')}${row('Share clipboard with phone', 'Copy on one, paste on the other.', '<span class="sw on"></span>')}${row('Let the phone control volume and slides', 'Slides need the Accessibility permission.', '<span class="sw on"></span>')}</div>
    <div class="gh">Files</div><div class="grp">${row('Save received files to', '', '<span class="val">Downloads</span>')}${row('Photos sent to the phone', 'Originals on the Mac are never changed.', `<span class="pop">Ask every time ${I('updown')}</span>`)}</div></div></div></div>`,

  settingsPhone: d => `<div class="back"><div class="prefs"><div class="lights" style="padding:12px 14px 2px"><b></b><b style="background:var(--ctl)"></b><b style="background:var(--ctl)"></b></div>
    <div class="tabs"><div class="tab">${I('gear')}General</div><div class="tab on">${I('phone')}Phone</div><div class="tab">${I('msg')}Quick Replies</div></div>
    <div style="padding:14px 22px 22px"><div class="grp">${row(`<b>${B(d.phone)}</b>`, 'Paired', '<span class="btn red">Forget This Phone…</span>')}</div>
    <div class="gh">Quick Replies <span class="sub">shown here to compare; this is the third tab</span></div><div class="grp">${d.replies.map(r => row(B(r), '', `<span class="btn icon">${I('trash')}</span>`)).join('')}${row('<span style="color:var(--text3)">New quick reply</span>', '', '<span class="btn dis">Add</span>')}</div></div></div></div>`,

  timeUp: () => `<div class="back" style="place-items:start end;padding:20px"><div class="banner"><span class="tile" style="width:36px;height:36px;background:var(--accent)">${I('camera')}</span><div class="grow"><b>Phone camera: time is up</b><div>It turns off in 30 seconds. Open Options to keep it on.</div></div></div>
    <div class="menu" style="width:200px;position:absolute;top:96px;right:30px">${['15 more minutes','30 more minutes','1 more hour','Choose a time…'].map(t => `<div class="mi">${t}</div>`).join('')}<div class="msep"></div><div class="mi" style="color:var(--red)">Turn off now</div></div></div>`,

  menu: d => `<div class="menu"><div class="mh"><div class="grow"><div class="clamp2" style="font-weight:600">${B(d.phone)}</div><div class="sub"><i class="dot"></i>Connected${d.battery == null ? '' : ` · Battery ${d.battery}%`}</div></div></div>
    <div class="msep"></div><div class="mi">${I('video')}<span class="grow t1">Camera on · <span class="num">14:32</span></span><span class="btn">Turn Off</span></div>
    ${d.transfers.length ? `<div class="msep"></div><div class="mhead">Receiving</div><div class="mi"><div class="grow"><div style="overflow:hidden;white-space:nowrap">${E(mid(d.transfers[0][0], 36))}</div><div class="bar"><i style="width:${d.transfers[0][2]}%"></i></div></div>${I('x')}</div>` : ''}
    <div class="msep"></div><div class="mi">Show Phone Screen</div><div class="mi">Send Files…</div><div class="mi">Send Browser Page to Phone</div><div class="mi">Ring Phone</div><div class="mi">Browse Phone Files</div>
    <div class="msep"></div>${d.error ? `<div class="mi" style="color:var(--red);font-size:12px">${d.error}</div><div class="msep"></div>` : ''}<div class="mi">Open Wasla</div><div class="mi">Settings…<span class="k">⌘,</span></div><div class="mi">Quit Wasla<span class="k">⌘Q</span></div></div>`
};
function cameraScreen(d, on) {
  return mac(d, 'camera', 'Camera', on ? 'On. It stays on when its window is closed.' : 'Off', (on ? glass(tb('screen','Show Window')) : '') + glass(tb('video', on ? 'Turn Off' : 'Turn On', 'text prom')), `<div class="form">
    <div class="preview${on ? ' live' : ''}">${on ? `<span class="pill-live"><i class="dot live"></i>Live · <span class="num">14:32</span> left</span>${I('video')}<span>The phone’s picture shows here and in its window</span>` : `${I('video')}<span>Camera is off</span>`}</div>
    <div class="grp" style="margin-top:14px">${row('Camera', 'Which side of the phone', '<span class="segc"><span class="on">Back</span><span>Front</span></span>')}
      ${on ? row('Turns off at 7:22 PM', 'Wasla asks first.', `<span class="pop">Add time ${I('updown')}</span>`) : row('Turn off after', 'Wasla asks first, then turns it off if you do not answer.', `<span class="pop">1 minute ${I('updown')}</span>`)}
      ${row('“Wasla” camera in other apps', 'Zoom, FaceTime and others. Turn the camera on here first.', '<span class="btn">Add Camera</span>')}</div></div>`);
}
function qr() {
  let r = '', s = 7;
  const finder = (x, y) => x < 7 && y < 7 || x > 17 && y < 7 || x < 7 && y > 17;
  for (let y = 0; y < 25; y++) for (let x = 0; x < 25; x++) { s = (s * 75 + 74) % 65537; if (!finder(x, y) && s % 2) r += `M${x} ${y}h1v1h-1z`; }
  for (const [x, y] of [[0,0],[18,0],[0,18]]) r += `M${x} ${y}h7v7h-7zM${x+1} ${y+1}v5h5v-5zM${x+2} ${y+2}h3v3h-3z`;
  return `<svg viewBox="0 0 25 25" width="200" height="200" role="img" aria-label="Sample pairing code"><path fill="#000" fill-rule="evenodd" d="${r}"/></svg>`;
}

/* ---------- Phone ---------- */
const status = '<div class="status"><span>9:41</span><i></i></div>';
const nav = on => `<div class="nav">${[['house','Home'],['swap','Transfers'],['gear','Settings']].map(([i, l]) => `<span class="${l === on ? 'on' : ''}"><em>${I(i)}</em>${l}</span>`).join('')}</div>`;
const head = (t, s) => `<div class="phead"><h4>${t}</h4>${s ? `<div>${s}</div>` : ''}</div>`;
const phone = inner => `<div class="phone">${status}${inner}<div class="gesture"></div></div>`;
const pr = (icon, title, sub, end = '') => `<div class="pr">${icon ? I(icon) : ''}<div class="grow"><b>${title}</b>${sub ? `<small>${sub}</small>` : ''}</div>${end}</div>`;
const sw = on => `<span class="psw${on ? ' on' : ''}"></span>`;
const pt = t => `<div class="pc">${pr(t[2] < 100 ? 'up' : 'check', `<span class="clamp2">${E(t[0])}</span>`, t[1].replace('From phone','To Mac').replace('Sent to phone','From Mac'), t[2] < 100 ? '<span class="pbtn text">Cancel</span>' : '')}${t[2] < 100 ? `<div class="pbar"><i style="width:${t[2]}%"></i></div><div style="height:8px"></div>` : ''}</div>`;
const sheet = (base, inner, w = 440) => `<div style="position:relative;width:1100px;height:740px">${base}<div style="position:absolute;inset:0;border-radius:18px;background:rgba(0,0,0,.28)"></div><div class="mac" style="position:absolute;left:${(1100 - w) / 2}px;top:90px;width:${w}px;height:auto;display:block;padding:18px 20px;box-shadow:0 20px 60px rgba(0,0,0,.35),inset 0 0 0 1px var(--win-edge)">${inner}</div></div>`;
const buttons = (a, b) => `<div style="display:flex;justify-content:flex-end;gap:8px;margin-top:14px"><span class="btn">${a}</span><span class="btn prom">${b}</span></div>`;
const input = t => `<div class="field" style="border-radius:7px;margin-top:8px">${t}</div>`;
Object.assign(screens, {
  wireless: d => sheet(screens.apps(data.empty), `<b style="font-size:15px">Pair for Phone Screen and Apps</b><p class="sub" style="margin:6px 0 4px">Turn on Wireless debugging in the phone’s Developer options, choose “Pair device with pairing code”, and type what it shows.</p>${input('IP address:port')}${input('Pairing code')}${buttons('Cancel','Pair')}`),
  editor: d => sheet(screens.files(d), `<b style="font-size:15px">meeting-notes.txt</b><div class="sub">Saved to the phone</div><div style="border:1px solid var(--sep);border-radius:8px;margin-top:10px;padding:10px 12px;height:330px;font:12px/1.6 ui-monospace,Menlo,monospace;white-space:pre-wrap">Agenda\n1. Delivery dates\n2. Budget for January\n3. Next visit</div>${buttons('Close','Save')}`, 640),
  openEdits: d => screens.files(d).replace('<div class="table">','<div class="table"><div class="note" style="margin:0 20px 8px;align-items:center">' + I('edit') + '<span class="grow">meeting-notes.txt is open for editing · Saved to the phone</span><span class="btn">Show</span><span class="btn">Done</span></div>'),
  scheduled: d => sheet(screens.messages(d), `<b style="font-size:15px">Scheduled Messages</b><div class="grp" style="margin-top:10px">${row('<b>Sara Ahmed</b>: Do not forget the drawings','Tomorrow 9:00 AM · Waiting','<span class="btn">Cancel</span>')}${row('<b>Omar</b>: Happy birthday!','Yesterday 8:00 AM · Missed its time. Not sent','<span class="btn">Send Now…</span><span class="btn">Cancel</span>')}</div><div class="foot">The phone keeps these and sends them, even when the Mac is off.</div>${buttons('Close','New Message')}`, 500),
  sendLater: d => sheet(screens.messages(d), `<b style="font-size:15px">Send Later</b><div class="grp" style="margin-top:10px">${row('Time','',`<span class="pop">23 Dec, 8:00 PM ${I('updown')}</span>`)}</div><p class="sub" style="margin:8px 2px 0">Your phone sends it, so it must be on and have signal then. Normal message charges apply.</p>${buttons('Cancel','Schedule')}`, 360),
  history: d => mac(d, 'transfers', 'Transfers', '', glass(`<span class="tb seg">Current</span><span class="tb seg on">History</span>`) + glass(`<span class="tb text" style="padding:0 10px">Clear History…</span>`), d.transfers.length ? `<div class="form" style="max-width:680px"><div class="gh">Today</div><div class="grp">${row('presentation-final.key','Sent · 48.2 MB · 6:10 PM','',fileIcon('a.key'))}${row('boarding-pass.pdf','Received · 184 KB · 1:32 PM',`<span class="btn icon">${I('search')}</span>`,fileIcon('a.pdf'))}${row('video.mp4','<span style="color:var(--red)">Failed · 1.2 GB · 9:04 AM</span>','',fileIcon('a.mp4'))}</div></div>` : nothing('clock','No History','Everything sent and received is listed here.')),
  photoAsk: d => sheet(screens.home(d), `<div style="text-align:center"><b style="font-size:15px">How should the photos be sent?</b><p class="sub">Your originals on the Mac are not changed. You can set a fixed choice in Settings.</p>${['Original','JPEG','Smaller JPEG'].map((t,i) => `<span class="btn${i ? '' : ' prom'}" style="display:flex;justify-content:center;margin-top:6px">${t}</span>`).join('')}<span class="btn" style="display:flex;justify-content:center;margin-top:12px">Cancel</span></div>`, 280),
  incoming: d => { const who = d.calls.length ? d.calls[0][0] || 'Unknown caller' : 'Sara Ahmed'; return `<div style="position:relative;width:1100px;height:740px">${screens.home(d).replace('<div class="form">', `<div class="form"><div class="grp" style="margin-bottom:10px">${row(`<b>${E(who)}</b>`, 'Incoming call on your phone', '<span class="btn red">Reject</span><span class="btn">Silence</span>', `<span class="avatar">${I('phone')}</span>`)}</div>`)}<div class="banner" style="position:absolute;top:14px;right:14px"><span class="tile" style="width:36px;height:36px;background:var(--green)">${I('phone')}</span><div class="grow"><b>Incoming call</b><div dir="auto" class="clamp2">${E(who)}</div></div></div></div>`; },
  pPair: () => phone(`<div class="pbody" style="display:flex;flex-direction:column;justify-content:flex-end;padding:0 24px 20px"><div style="margin:auto 0"><h4 style="font-size:32px;font-weight:600;line-height:1.15;margin:0 0 12px">Connect to your Mac</h4><p style="color:var(--p-text2);margin:0;font-size:16px">Put both on the same Wi-Fi, open Wasla on the Mac, and scan the code it shows.</p></div>
    <p style="color:var(--p-text2);text-align:center;font-size:13px">Encrypted. No outside server.</p><span class="pbtn wide">${I('qr')}Scan QR Code</span></div>`),
  pScan: () => `<div class="phone">${status}<div class="appbar">${I('arrowL')}Scan QR code</div><div class="scan"><div class="frame-scan"></div><p style="position:absolute;bottom:32px;left:32px;right:32px;color:#fff;text-align:center">Point at the code in Wasla on your Mac</p></div><div class="gesture"></div></div>`,
  pHome: d => phone(head('Wasla', `<span style="color:var(--p-green)">●</span> Connected to ${B(d.mac)}`) + `<div class="pbody">
    ${d.transfers.slice(0, 1).map(pt).join('')}
    <div class="pc">${pr('scan','Scan document','Arrives on the Mac as a PDF', I('chev'))}${pr('clip','Send clipboard to Mac','The Mac’s clipboard arrives here by itself', I('chev'))}${pr('share','Send a file','Use Share in any app, then choose Wasla')}</div>
    <div class="pl">Mac remote</div><div class="pc"><div class="remote">${['volD','mute','volU','prev','play','next'].map(i => `<span>${I(i)}</span>`).join('')}</div></div>
    ${d.scheduled ? `<div class="pl">${plural(d.scheduled, 'scheduled message')}</div><div class="pc">${pr('clock', B(d.threads[0][0]), 'Tomorrow 9:00 AM · Waiting', '<span class="pbtn text">Cancel</span>')}</div>` : ''}</div>${nav('Home')}`),
  pSetup: d => phone(head('Wasla', `<span style="color:var(--p-green)">●</span> Connected to ${B(d.mac)}`) + `<div class="pbody"><div class="pl">Finish setting up</div>
    <div class="pc">${pr('battery','Stay connected','Allow background use. On Samsung, also add Wasla to “Never sleeping apps”.', '<span class="pbtn tonal">Allow</span>')}${pr('bell','Notifications on your Mac','Read your phone’s notifications', '<span class="pbtn tonal">Allow</span>')}${pr('folder','Files on your Mac','Needs “All files access”', '<span class="pbtn tonal">Allow</span>')}${pr('phone','Calls, messages and contacts','See and start them from the Mac', '<span class="pbtn tonal">Allow</span>')}</div>
    <div class="pc">${pr('scan','Scan document','Arrives on the Mac as a PDF', I('chev'))}${pr('clip','Send clipboard to Mac','', I('chev'))}</div></div>${nav('Home')}`),
  pTransfers: d => phone(head('Transfers', d.transfers.length ? '1 in progress' : '') + `<div class="pbody">${d.transfers.length ? d.transfers.map(pt).join('') + `<div style="display:flex;justify-content:space-between;padding:4px 8px"><span class="pbtn text">Open Downloads</span><span class="pbtn text">Clear finished</span></div>` : `<div style="text-align:center;color:var(--p-text2);padding:110px 30px">No transfers yet.<br>Share a file to Wasla to send it to your Mac.</div>`}</div>` + nav('Transfers')),
  pSettings: d => phone(head('Settings') + `<div class="pbody"><div class="pl">On your Mac</div><div class="pc">${pr('bell','Notifications','Choose which apps', sw(1))}${pr('folder','File browsing','Your Mac can open folders', sw(1))}${pr('photo','Send new photos','Saved in Downloads/Wasla Photos', sw(0))}</div>
    <div class="pl">Allowed</div><div class="pc">${pr('phone','Calls','', I('check'))}${pr('msg','Messages','', I('check'))}${pr('person','Call history and contacts','', I('check'))}</div>
    <div class="pc">${pr('laptop', B(d.mac), 'Paired', '<span class="pbtn text" style="color:var(--p-red)">Unpair</span>')}</div></div>` + nav('Settings')),
  pApps: d => phone(`<div class="appbar">${I('arrowL')}Notification apps</div><div class="pbody"><div class="pl">Which notifications reach your Mac</div>${d.apps.length ? `<div class="pc">${d.apps.slice(0, 9).map((a, i) => `<div class="pr"><span class="tile" style="width:36px;height:36px;border-radius:11px;background:${tint(a)}">${appInitial(a)}</span><div class="grow"><b class="t1">${E(a)}</b></div>${sw(i % 3 !== 2)}</div>`).join('')}</div>` : `<div style="text-align:center;color:var(--p-text2);padding:110px 30px">Apps appear here after they send their first notification.</div>`}</div>`)
});

window.Wasla = { render: (name, set) => autoDir(screens[name](data[set] || data.demo)) };
})();
