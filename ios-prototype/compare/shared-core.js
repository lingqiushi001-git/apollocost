(function() {
  const STORAGE_KEY = 'apollocost_compare_v3';

  const ICON_POOL = [
    { id: 'food', svg: '<path d="M7 3v7a3 3 0 0 0 6 0V3"/><path d="M10 3v18"/><path d="M18 3v18"/><path d="M18 3c2 2 2 7 0 9"/>' },
    { id: 'transit', svg: '<rect x="5" y="3" width="14" height="15" rx="3"/><path d="M5 11h14"/><path d="M8 21l2-3"/><path d="M16 21l-2-3"/>' },
    { id: 'tech', svg: '<rect x="6" y="3" width="12" height="18" rx="6"/><path d="M12 7v4"/>' },
    { id: 'office', svg: '<rect x="3" y="7" width="18" height="13" rx="2"/><path d="M8 7V5a2 2 0 0 1 2-2h4a2 2 0 0 1 2 2v2"/>' },
    { id: 'home', svg: '<path d="M3 10l9-7 9 7"/><path d="M5 10v10h14V10"/>' },
    { id: 'drink', svg: '<path d="M5 8h11v6a5 5 0 0 1-11 0V8Z"/><path d="M16 10h2a2 2 0 0 1 0 4h-2"/>' },
    { id: 'medical', svg: '<rect x="4" y="4" width="16" height="16" rx="4"/><path d="M12 8v8"/><path d="M8 12h8"/>' },
    { id: 'travel', svg: '<path d="M3 12l18-7-7 18-3-8-8-3Z"/>' },
    { id: 'shop', svg: '<path d="M6 7h12l1 13H5L6 7Z"/><path d="M9 7V5a3 3 0 0 1 6 0v2"/>' },
    { id: 'star', svg: '<path d="M12 3l2.6 5.4 6 .8-4.3 4.2 1 6-5.3-2.8-5.3 2.8 1-6L3.4 9.2l6-.8L12 3Z"/>' },
    { id: 'gift', svg: '<rect x="3" y="8" width="18" height="13" rx="2"/><path d="M12 8v13"/><path d="M3 12h18"/>' },
    { id: 'other', svg: '<circle cx="12" cy="12" r="8"/><path d="M12 8v4l3 2"/>' }
  ];

  const SWATCHES = [
    { bg: '#FFF0EA', fg: '#D9643A' },
    { bg: '#ECF3FE', fg: '#2563EB' },
    { bg: '#EEF6F1', fg: '#1D8A5B' },
    { bg: '#F1F0FE', fg: '#6155D6' },
    { bg: '#FFF5E6', fg: '#C7771A' },
    { bg: '#FDF0F4', fg: '#C44572' }
  ];

  const DEFAULT_CATEGORIES = {
    expense: [
      { id: 'food', name: '餐饮', bg: '#FFF0EA', fg: '#D9643A', svg: ICON_POOL[0].svg, children: [
        { id: 'food_bf', name: '早餐' }, { id: 'food_ln', name: '午餐' }, { id: 'food_dn', name: '晚餐' }, { id: 'food_sn', name: '零食水果' }
      ]},
      { id: 'transit', name: '交通', bg: '#F1F0FE', fg: '#6155D6', svg: ICON_POOL[1].svg, children: [
        { id: 'tr_sub', name: '地铁公交' }, { id: 'tr_taxi', name: '网约车' }, { id: 'tr_fuel', name: '加油停车' }
      ]},
      { id: 'tech', name: '数码', bg: '#ECF3FE', fg: '#2563EB', svg: ICON_POOL[2].svg, children: [
        { id: 'tc_gear', name: '外设硬件' }, { id: 'tc_saas', name: '软件订阅' }
      ]},
      { id: 'office', name: '办公', bg: '#EEF6F1', fg: '#1D8A5B', svg: ICON_POOL[3].svg, children: [
        { id: 'of_mat', name: '耗材文具' }, { id: 'of_prt', name: '打印快递' }
      ]},
      { id: 'home', name: '居家', bg: '#FFF5E6', fg: '#C7771A', svg: ICON_POOL[4].svg, children: [
        { id: 'hm_rent', name: '房租物业' }, { id: 'hm_util', name: '水电宽带' }
      ]},
      { id: 'drink', name: '饮品', bg: '#FDF0F4', fg: '#C44572', svg: ICON_POOL[5].svg, children: [] },
      { id: 'medical', name: '医疗', bg: '#EAF8F6', fg: '#158073', svg: ICON_POOL[6].svg, children: [] },
      { id: 'travel', name: '差旅', bg: '#ECF5FF', fg: '#1D75D6', svg: ICON_POOL[7].svg, children: [] },
      { id: 'shop', name: '购物', bg: '#FFF2EE', fg: '#D64535', svg: ICON_POOL[8].svg, children: [
        { id: 'sh_daily', name: '日用百货' }, { id: 'sh_cloth', name: '服饰鞋包' }
      ]},
      { id: 'other', name: '其他', bg: '#F1F3F5', fg: '#556360', svg: ICON_POOL[11].svg, children: [] }
    ],
    income: [
      { id: 'salary', name: '薪资', bg: '#EAF8F0', fg: '#17874F', svg: '<rect x="3" y="6" width="18" height="12" rx="2"/><circle cx="12" cy="12" r="3"/>', children: [] },
      { id: 'bonus', name: '奖金', bg: '#FFF6E5', fg: '#C27413', svg: ICON_POOL[9].svg, children: [] },
      { id: 'invest', name: '理财', bg: '#ECF4FF', fg: '#1D75D6', svg: '<path d="M4 17l5-5 4 4 7-8"/><path d="M16 8h4v4"/>', children: [] },
      { id: 'parttime', name: '兼职', bg: '#F2EFFE', fg: '#684ED4', svg: '<rect x="4" y="5" width="16" height="14" rx="3"/><path d="M8 11h8"/><path d="M8 15h5"/>', children: [] },
      { id: 'inc_other', name: '其他', bg: '#EEF6F1', fg: '#158073', svg: '<circle cx="12" cy="12" r="8"/><path d="M9 12h6"/><path d="M12 9v6"/>', children: [] }
    ],
    transfer: { id: 'fx', name: '转账', bg: '#EDF5FF', fg: '#1D75D6', svg: '<path d="M7 10h12l-3-3"/><path d="M17 14H5l3 3"/>' }
  };

  const CURRENCIES = {
    CNY: { code: 'CNY', name: '人民币', sym: '¥' },
    USD: { code: 'USD', name: '美元', sym: '$' },
    HKD: { code: 'HKD', name: '港币', sym: 'HK$' },
    GBP: { code: 'GBP', name: '英镑', sym: '£' }
  };

  const PALETTES = [
    { id: 'celadon', name: '青瓷玉绿', swatch: '#158073' },
    { id: 'cobalt', name: '晴光金融蓝', swatch: '#1B6EF3' },
    { id: 'warmtea', name: '暖杏茶褐', swatch: '#9A633C' },
    { id: 'graphite', name: '极简石墨', swatch: '#2D3748' }
  ];

  const FONTS = [
    { id: 'DIN', label: 'ICDIN-Bold（默认）' },
    { id: 'Menlo', label: 'Menlo 等宽' },
    { id: 'Verdana', label: 'Verdana' },
    { id: 'TrebuchetMS', label: 'Trebuchet MS' },
    { id: 'ArialRoundedMT', label: 'Arial Rounded' },
    { id: 'AppleSDGothicNeo', label: 'SD Gothic' },
    { id: 'Chalkduster', label: 'Chalkduster' },
    { id: 'ChalkboardSE', label: 'Chalkboard' }
  ];

  const SETTINGS_GROUPS = [
    { group: '安全与云', rows: [
      { title: '密码保护', tag: '未开启（占位）', action: 'readonly_lock' },
      { title: 'iCloud 云同步', tag: '未启用（Phase 5）', action: 'readonly_icloud' }
    ]},
    { group: '数据进出与识别', rows: [
      { title: '账单导入', tag: '模板 / 微信 CSV', action: 'import' },
      { title: '账单导出', tag: '3 表 Excel (.xlsx)', action: 'excel' },
      { title: '截图导入', tag: '本机 Vision OCR', action: 'ocr' }
    ]},
    { group: '账务模块', rows: [
      { title: '周期管理', tag: '2 个计划', action: 'tab_assets_rec' },
      { title: '分期管理', tag: '2 个计划', action: 'tab_assets_inst' },
      { title: '分类管理', tag: '一二级自定义', action: 'cats' },
      { title: '标签管理', tag: '分组流式标签', action: 'tags' },
      { title: '预算功能', tag: '周/月/年 + 结转', action: 'budget' },
      { title: '报销功能', tag: '分批 / 拆单 / 结案', action: 'todo' },
      { title: '货币和汇率', tag: '4 币种自定义', action: 'currency' }
    ]},
    { group: '核心偏好与记账', rows: [
      { title: '资产设置', tag: '12 项细则', action: 'assets_pref' },
      { title: '统计设置', tag: '7 图表排序', action: 'tab_stats' },
      { title: '模板设置', tag: '3 个快捷模板', action: 'tpl' },
      { title: '退款设置', tag: '退款入账与净额', action: 'refund_pref' },
      { title: '多账本功能', tag: '9 套预设模板', action: 'books' },
      { title: '存钱功能', tag: '虚拟目标进度', action: 'tab_assets_sav' },
      { title: '记账位置', tag: '未启用（占位）', action: 'readonly_loc' },
      { title: '账单图片', tag: '最多 3 张 · 本机', action: 'img_pref' },
      { title: '时间设置', tag: '24h / 周一起始', action: 'time_pref' },
      { title: '记账地图', tag: '未启用（占位）', action: 'readonly_loc' }
    ]},
    { group: '备份与迁移', rows: [
      { title: '备份与恢复', tag: 'v3 完整包预检', action: 'backup' }
    ]},
    { group: '体验增强', rows: [
      { title: '效率', tag: '秒开 / 每日提醒 / URL', action: 'eff_pref' },
      { title: '个性化', tag: '16 项交互开关', action: 'pers_pref' },
      { title: '外观、主题与字体', tag: '4 配色 · 夜间模式', action: 'appearance' }
    ]},
    { group: '帮助与语言', rows: [
      { title: '常见问题', tag: '3 条说明', action: 'faq' },
      { title: '使用指南', tag: '快速上手', action: 'guide' },
      { title: '帮助与反馈', tag: '草稿生成', action: 'feedback' },
      { title: '分享给朋友', tag: 'ApolloCost v1.0', action: 'share' },
      { title: '语言设置', tag: '简体中文 / English', action: 'lang' }
    ]}
  ];

  function defaultState() {
    return {
      theme: window.APOLLO_DESIGN === 'c' ? 'dark' : 'light',
      palette: 'celadon',
      colorMode: 0,
      fontId: 'DIN',
      activeTab: 'ledger',
      activeBookId: 'book_main',
      month: '2026-12',
      filterChip: 'all',
      walletCardIdx: 0,
      statsPeriod: 'month',
      statsMetric: 'expense',
      statsChartType: 'bar',
      statsBarIdx: 5,
      assetTrendMetric: 'net',
      assetSubTab: 'accounts',
      hideAssets: false,
      rates: { CNY: 1.0, USD: 7.20, HKD: 0.92, GBP: 9.15 },
      categories: JSON.parse(JSON.stringify(DEFAULT_CATEGORIES)),
      books: [
        { id: 'book_main', name: '日常主账本', currency: 'CNY', budget: 6900, carryOver: 320, preset: '日常账本' },
        { id: 'book_trip', name: '差旅报销账本', currency: 'CNY', budget: 3000, carryOver: 0, preset: '旅游' },
        { id: 'book_home', name: '新居装修账本', currency: 'CNY', budget: 20000, carryOver: 0, preset: '装修' }
      ],
      accounts: [
        { id: 'acc_cmb', name: '招商储蓄卡', group: '资金', currency: 'CNY', balance: 48620.00 },
        { id: 'acc_cash', name: '现金钱包', group: '资金', currency: 'CNY', balance: 1280.00 },
        { id: 'acc_usd', name: '美元钱包', group: '资金', currency: 'USD', balance: 240.00 },
        { id: 'acc_hkd', name: '港币钱包', group: '资金', currency: 'HKD', balance: 1280.00 },
        { id: 'acc_credit', name: '招商信用卡', group: '信用', currency: 'CNY', balance: -2450.00, limit: 30000, dueDays: 5 },
        { id: 'acc_fund', name: '稳健货币基金', group: '投资', currency: 'CNY', balance: 32000.00 },
        { id: 'acc_lent', name: '借出 · 张明', group: '应收', currency: 'CNY', balance: 3000.00, interest: 60 },
        { id: 'acc_borrow', name: '借入 · 周转', group: '应付', currency: 'CNY', balance: -5000.00 }
      ],
      entries: [
        { id: 'tx_1', bookId: 'book_main', date: '2026-12-07', type: 'expense', catId: 'food', subCatName: '午餐', title: '轻食沙拉午餐', accountId: 'acc_cmb', currency: 'CNY', amount: 36.00, refunded: 0, reimbStatus: 'none', badge: '' },
        { id: 'tx_mouse', bookId: 'book_main', date: '2026-12-07', type: 'expense', catId: 'tech', subCatName: '外设硬件', title: '无线静音鼠标', accountId: 'acc_cmb', currency: 'CNY', amount: 12.30, refunded: 2.00, reimbStatus: 'none', badge: '已退 ¥2.00' },
        { id: 'tx_office', bookId: 'book_main', date: '2026-12-07', type: 'expense', catId: 'office', subCatName: '耗材文具', title: '采购测试耗材', accountId: 'acc_credit', currency: 'CNY', amount: 64.00, refunded: 0, reimbStatus: 'pending', badge: '待报销' },
        { id: 'tx_fx', bookId: 'book_main', date: '2026-12-07', type: 'transfer', catId: 'fx', title: '转入美元钱包', accountId: 'acc_cmb', toAccountId: 'acc_usd', currency: 'USD', amount: 7.20, origAmount: 1.00, rate: 7.20, refunded: 0, reimbStatus: 'none', badge: 'USD @ 7.20' },
        { id: 'tx_hkd', bookId: 'book_main', date: '2026-12-07', type: 'transfer', catId: 'fx', title: '港币还招行信用卡', accountId: 'acc_hkd', toAccountId: 'acc_credit', currency: 'HKD', amount: 460.00, origAmount: 500.00, rate: 0.92, refunded: 0, reimbStatus: 'none', badge: 'HKD→CNY' },
        { id: 'tx_inst', bookId: 'book_main', date: '2026-12-06', type: 'expense', catId: 'tech', subCatName: '外设硬件', title: 'MacBook Pro 分期', accountId: 'acc_credit', currency: 'CNY', amount: 1236.00, refunded: 0, reimbStatus: 'none', badge: '8/12期 本+息', instMeta: '本金 ¥1,200 + 利息 ¥36' },
        { id: 'tx_dinner', bookId: 'book_main', date: '2026-12-06', type: 'expense', catId: 'food', subCatName: '晚餐', title: '双人轻食晚餐', accountId: 'acc_cmb', currency: 'CNY', amount: 112.00, refunded: 0, reimbStatus: 'none', badge: '组合付款', split: '招商储蓄卡 ¥62 + 现金 ¥50' },
        { id: 'tx_rec', bookId: 'book_main', date: '2026-12-05', type: 'expense', catId: 'home', subCatName: '水电宽带', title: '家庭千兆宽带', accountId: 'acc_cmb', currency: 'CNY', amount: 99.00, refunded: 0, reimbStatus: 'none', badge: '周期账单' },
        { id: 'tx_rent', bookId: 'book_main', date: '2026-12-05', type: 'expense', catId: 'home', subCatName: '房租物业', title: '12月房租与物业', accountId: 'acc_cmb', currency: 'CNY', amount: 2853.00, refunded: 0, reimbStatus: 'none', badge: '' },
        { id: 'tx_salary', bookId: 'book_main', date: '2026-12-01', type: 'income', catId: 'salary', title: '12月薪资入账', accountId: 'acc_cmb', currency: 'CNY', amount: 18500.00, refunded: 0, reimbStatus: 'none', badge: '' }
      ],
      overdueRecurring: [
        { id: 'ov_1', title: '云存储会员（200GB）', catId: 'tech', amount: 21.00, due: '2026-12-06' },
        { id: 'ov_2', title: '影音连续包月', catId: 'other', amount: 25.00, due: '2026-12-07' }
      ],
      installments: [
        { id: 'in_1', title: 'MacBook Pro 12期', account: '招商信用卡', precision: '2位 · 四舍五入', remain: 4, perTerm: 1236.00, virtualDebt: 4800.00 },
        { id: 'in_2', title: 'iPhone 24期厘级计划', account: '招商信用卡', precision: '3位厘级 · 差额首期', remain: 16, perTerm: 374.96, restoreCredit: 1200.00 }
      ],
      recurringPlans: [
        { id: 'rp_1', title: '家庭千兆宽带', rule: '每月 5 日 · 前台主锁', amount: 99.00, currency: 'CNY', paused: false },
        { id: 'rp_2', title: '咖啡基金储值', rule: '每周 一/三/五', amount: 25.00, currency: 'CNY', paused: false }
      ],
      savingsGoals: [
        { id: 'sg_1', name: '日本关西旅行基金', target: 12000, saved: 6800 }
      ],
      importHistory: [
        { id: 'ih_1', file: '微信支付账单(202612).csv', source: '微信 CSV', added: 18, skipped: 4, date: '2026-12-07' },
        { id: 'ih_2', file: 'Apollo_历史账单.xlsx', source: '模板 XLSX', added: 12, skipped: 0, date: '2026-12-01' }
      ],
      ocrQueue: [
        { id: 'ocr_1', file: '微信截图_01.png', status: '多笔识别 (2)', imported: false, bills: [
          { title: '星巴克臻选', catId: 'drink', currency: 'CNY', amount: 38.00 },
          { title: '瑞幸生椰拿铁', catId: 'drink', currency: 'CNY', amount: 19.90 }
        ]},
        { id: 'ocr_2', file: 'AppStore_外币账单.png', status: '外币识别 (USD)', imported: false, bills: [
          { title: 'CloudKit 开发者订阅', catId: 'tech', currency: 'USD', amount: 12.00 }
        ]},
        { id: 'ocr_3', file: '手写小票_模糊.jpg', status: '需手动补录', imported: false, bills: [] }
      ]
    };
  }

  let state = loadState();
  function loadState() {
    const def = defaultState();
    try {
      const raw = localStorage.getItem(STORAGE_KEY);
      if (raw) {
        const p = JSON.parse(raw);
        if (p && Array.isArray(p.entries)) {
          return Object.assign(def, p, { categories: p.categories || def.categories });
        }
      }
    } catch (e) {}
    return def;
  }
  function saveState() {
    try { localStorage.setItem(STORAGE_KEY, JSON.stringify(state)); } catch (e) {}
  }

  function fmt(n, sym) {
    const s = sym || '¥';
    return s + Number(n).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
  }
  function esc(str) {
    return String(str).replace(/[&<>"']/g, c => ({ '&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;' }[c]));
  }
  function findCat(id, type) {
    const cats = state.categories || DEFAULT_CATEGORIES;
    if (type === 'transfer' || id === 'fx') return cats.transfer;
    const all = cats.expense.concat(cats.income);
    return all.find(x => x.id === id) || all[0];
  }
  function getBook(id = state.activeBookId) {
    return state.books.find(b => b.id === id) || state.books[0];
  }
  function getAcc(id) {
    return state.accounts.find(a => a.id === id) || state.accounts[0];
  }
  function netExp(e) {
    return Math.max(0, Number(e.amount) - Number(e.refunded || 0));
  }

  let toastTimer = null;
  function showToast(msg) {
    const el = document.getElementById('toast');
    if (!el) return;
    el.textContent = msg;
    el.classList.add('show');
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => el.classList.remove('show'), 2200);
  }

  function applyVisualTheme() {
    const mode = window.APOLLO_DESIGN || 'a';
    if (mode === 'a') {
      document.body.setAttribute('data-theme', state.theme || 'light');
      document.body.setAttribute('data-palette', state.palette || 'celadon');
      const outerTheme = document.getElementById('outer-theme-btn');
      if (outerTheme) outerTheme.textContent = state.theme === 'dark' ? '切换浅色' : '切换夜间';
      document.querySelectorAll('[data-outer-pal]').forEach(b => {
        b.classList.toggle('active', b.dataset.outerPal === state.palette);
      });
    }
    document.body.setAttribute('data-color-mode', String(state.colorMode || 0));
  }

  function calcSummary() {
    const book = getBook();
    const list = state.entries.filter(e => e.bookId === book.id);
    let exp = 0, inc = 0;
    list.forEach(e => {
      if (e.type === 'expense') exp += netExp(e);
      if (e.type === 'income') inc += Number(e.amount);
    });
    const availBudget = Number(book.budget) + Number(book.carryOver || 0);
    const remainBudget = availBudget - exp;
    const pct = availBudget > 0 ? Math.min(100, Math.round((exp / availBudget) * 100)) : 0;
    return { book, list, exp, inc, availBudget, remainBudget, pct };
  }

  function calcAssets() {
    let total = 0, debt = 0;
    state.accounts.forEach(a => {
      const rate = state.rates[a.currency] || 1;
      const cny = a.balance * rate;
      if (cny >= 0) total += cny;
      else debt += Math.abs(cny);
    });
    return { total, debt, net: total - debt };
  }

  function renderTxRow(item, denseBadge) {
    const cat = findCat(item.catId, item.type);
    const acc = getAcc(item.accountId);
    const catDisp = item.subCatName ? `${cat.name}/${item.subCatName}` : cat.name;
    let sub = catDisp + ' · ' + acc.name;
    if (item.type === 'transfer') {
      const toAcc = getAcc(item.toAccountId);
      sub = acc.name + ' → ' + toAcc.name;
    } else if (item.badge && !denseBadge) {
      sub = catDisp + ' · ' + item.badge;
    }

    let amtText = '';
    let amtCls = 'amt-exp';
    if (item.type === 'expense') {
      amtText = '-' + fmt(netExp(item), CURRENCIES[item.currency || 'CNY'].sym);
    } else if (item.type === 'income') {
      amtCls = 'amt-inc';
      amtText = '+' + fmt(item.amount);
    } else {
      amtCls = 'amt-trf';
      amtText = '+' + fmt(item.origAmount || item.amount, CURRENCIES[item.currency || 'CNY'].sym);
    }

    const badgePill = denseBadge && item.badge ? `<span class="row-pill-tag">${esc(item.badge)}</span>` : '';

    return `
      <button type="button" class="tx-row pressable" data-tx-id="${item.id}">
        <div class="cat-icon" style="background:${cat.bg};color:${cat.fg};">
          <svg width="17" height="17" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">${cat.svg}</svg>
        </div>
        <div class="tx-info">
          <div class="tx-title">${esc(item.title)}</div>
          <div class="tx-sub">${esc(sub)}</div>
        </div>
        <div class="tx-right">
          <div class="tx-amt ${amtCls} num-ui">${amtText}</div>
          ${badgePill}
        </div>
      </button>`;
  }

  function renderLedger() {
    const mode = window.APOLLO_DESIGN || 'a';
    const sum = calcSummary();
    const assets = calcAssets();
    const container = document.getElementById('ledger-root');
    if (!container) return;

    let filtered = sum.list;
    if (mode === 'b') {
      if (state.filterChip === 'fx') filtered = sum.list.filter(x => x.currency !== 'CNY' || x.type === 'transfer');
      if (state.filterChip === 'reimb') filtered = sum.list.filter(x => x.reimbStatus === 'pending' || x.refunded > 0);
      if (state.filterChip === 'plan') filtered = sum.list.filter(x => (x.badge || '').includes('期') || (x.badge || '').includes('周期'));
    }

    const groups = {};
    filtered.forEach(e => {
      if (!groups[e.date]) groups[e.date] = [];
      groups[e.date].push(e);
    });
    const dates = Object.keys(groups).sort((a, b) => b.localeCompare(a));

    const listHtml = dates.map(d => {
      const items = groups[d];
      const dayExp = items.filter(x => x.type === 'expense').reduce((s, x) => s + netExp(x), 0);
      const label = d === '2026-12-07' ? '今天 · 12月7日' : (d === '2026-12-06' ? '昨天 · 12月6日' : d.slice(5));
      return `
        <section class="day-group">
          <div class="day-head">
            <span>${label}</span>
            <span class="num-ui">${dayExp > 0 ? '支出 ' + fmt(dayExp) : ''}</span>
          </div>
          <div class="day-card">${items.map(it => renderTxRow(it, mode === 'b')).join('')}</div>
        </section>`;
    }).join('');

    if (mode === 'a') {
      container.innerHTML = `
        <div class="top-bar">
          <button type="button" class="book-pill pressable" data-action="books">
            <span class="sync-dot"></span>
            <span class="book-name">${esc(sum.book.name)}</span>
            <span style="font-size:11px;color:var(--muted);">▾</span>
          </button>
          <span class="month-title">2026年12月</span>
          <div class="glass-pair">
            <button type="button" class="icon-circle pressable" data-action="appearance" aria-label="配色与夜间模式">
              <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M21 12.79A9 9 0 1 1 11.21 3 7 7 0 0 0 21 12.79Z"/></svg>
            </button>
            <button type="button" class="icon-circle pressable" data-action="search" aria-label="搜索">
              <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><circle cx="11" cy="11" r="7"/><path d="M20 20l-3.5-3.5"/></svg>
            </button>
            <button type="button" class="icon-circle pressable" data-action="todo" aria-label="待办提醒">
              <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M18 8a6 6 0 1 0-12 0c0 7-3 9-3 9h18s-3-2-3-9"/><path d="M13.73 21a2 2 0 0 1-3.46 0"/></svg>
            </button>
          </div>
        </div>

        <div class="scroll-body">
          <div class="hero-card">
            <div class="hero-top">
              <div>
                <div class="hero-lbl">本月支出（含结转预算 ¥${sum.availBudget.toLocaleString()}）</div>
                <div class="hero-amt num">${fmt(sum.exp)}</div>
              </div>
              <span class="hero-chip num-ui">已用 ${sum.pct}%</span>
            </div>
            <div class="prog-track"><div class="prog-fill" style="width:${sum.pct}%;"></div></div>
            <div class="hero-foot">
              <span>收入 <strong class="num-ui inc-txt">${fmt(sum.inc)}</strong></span>
              <span>余预算 <strong class="num-ui">${fmt(sum.remainBudget)}</strong></span>
            </div>
          </div>

          <div class="quick-strip">
            <button type="button" class="q-chip primary pressable" data-action="record">+ 记一笔</button>
            <button type="button" class="q-chip pressable" data-action="ocr">截图 OCR</button>
            <button type="button" class="q-chip pressable" data-action="import">账单导入</button>
            <button type="button" class="q-chip pressable" data-action="currency">多币种</button>
          </div>

          ${listHtml}
        </div>`;
    } else if (mode === 'b') {
      container.innerHTML = `
        <div class="top-bar-b">
          <div class="top-b-left">
            <button type="button" class="avatar-b pressable" data-action="books">${esc(sum.book.name.slice(0,1))}</button>
            <span class="title-b-main">账本</span>
            <button type="button" class="title-b-sub pressable" data-action="receipt">小票</button>
          </div>
          <div class="glass-pair">
            <button type="button" class="icon-circle pressable" data-action="search" aria-label="搜索">
              <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><circle cx="11" cy="11" r="7"/><path d="M20 20l-3.5-3.5"/></svg>
            </button>
            <button type="button" class="icon-circle pressable" data-action="todo" aria-label="提醒">
              <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M18 8a6 6 0 1 0-12 0c0 7-3 9-3 9h18s-3-2-3-9"/><path d="M13.73 21a2 2 0 0 1-3.46 0"/></svg>
            </button>
          </div>
        </div>

        <div class="seg-strip-b">
          <button type="button" class="seg-tab-b ${state.filterChip==='all'?'active':''}" data-fchip="all">全部明细</button>
          <button type="button" class="seg-tab-b ${state.filterChip==='fx'?'active':''}" data-fchip="fx">多币种</button>
          <button type="button" class="seg-tab-b ${state.filterChip==='reimb'?'active':''}" data-fchip="reimb">报销退款</button>
          <button type="button" class="seg-tab-b ${state.filterChip==='plan'?'active':''}" data-fchip="plan">分期周期</button>
        </div>

        <div class="tool-icons-b">
          <button type="button" class="t-btn-b primary pressable" data-action="record">+ 记一笔</button>
          <button type="button" class="t-btn-b pressable" data-action="ocr">OCR 扫账</button>
          <button type="button" class="t-btn-b pressable" data-action="import">CSV 导入</button>
          <button type="button" class="t-btn-b pressable" data-action="currency">汇率表</button>
        </div>

        <div class="scroll-body">
          <div class="kpi-bar-b">
            <div><div class="k-lbl">12月支出</div><div class="k-val num">${fmt(sum.exp)}</div></div>
            <div><div class="k-lbl">收入</div><div class="k-val num-ui inc-txt">${fmt(sum.inc)}</div></div>
            <div><div class="k-lbl">可用预算</div><div class="k-val num-ui">${fmt(sum.remainBudget)}</div></div>
          </div>
          ${listHtml}
        </div>`;
    } else {
      const activeWallet = state.walletCardIdx === 0;
      container.innerHTML = `
        <div class="top-bar">
          <button type="button" class="month-btn-c pressable" data-action="books">${esc(sum.book.name)} · 12月 ▾</button>
          <div style="display:flex;gap:8px;align-items:center;">
            <button type="button" class="add-pill-c pressable" data-action="record">+ 记一笔</button>
            <button type="button" class="icon-circle pressable" data-action="search" aria-label="搜索">
              <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><circle cx="11" cy="11" r="7"/><path d="M20 20l-3.5-3.5"/></svg>
            </button>
          </div>
        </div>

        <div class="scroll-body">
          <div class="wallet-deck-c">
            <button type="button" class="wallet-main-c pressable" data-action="switch_wallet">
              ${activeWallet ? `
                <div class="wc-head"><span>本月账本概览 · CNY</span><span class="wc-tag num-ui">预算 ${sum.pct}%</span></div>
                <div class="wc-metrics">
                  <div><div class="wc-lbl">支出</div><div class="wc-val num">${fmt(sum.exp)}</div></div>
                  <div><div class="wc-lbl">结余</div><div class="wc-val num-ui inc-txt">${fmt(sum.inc - sum.exp)}</div></div>
                </div>
              ` : `
                <div class="wc-head"><span>外币与净资产 · 折合 CNY</span><span class="wc-tag num-ui">4 币种</span></div>
                <div class="wc-metrics">
                  <div><div class="wc-lbl">净资产</div><div class="wc-val num">${fmt(assets.net)}</div></div>
                  <div><div class="wc-lbl">USD / HKD</div><div class="wc-val num-ui">$240 / HK$1,280</div></div>
                </div>
              `}
              <div class="wc-actions">
                <span class="wc-act" data-subact="ocr">截图 OCR</span>
                <span class="wc-act" data-subact="import">账单导入</span>
                <span class="wc-act" data-subact="todo">待办 (${state.overdueRecurring.length})</span>
              </div>
            </button>
            <button type="button" class="wallet-peek-c pressable" data-action="switch_wallet">${activeWallet ? '外币资产' : '账本概览'}</button>
          </div>
          ${listHtml}
        </div>`;
    }

    container.querySelectorAll('[data-fchip]').forEach(b => b.addEventListener('click', () => { state.filterChip = b.dataset.fchip; saveState(); renderLedger(); }));
    container.querySelectorAll('[data-tx-id]').forEach(b => b.addEventListener('click', () => openEntryDetail(b.dataset.txId)));
    container.querySelectorAll('[data-action]').forEach(b => b.addEventListener('click', e => {
      const sub = e.target.closest('[data-subact]');
      if (sub) { e.stopPropagation(); handleAction(sub.dataset.subact); return; }
      handleAction(b.dataset.action);
    }));
  }

  // 渲染 Tab2 统计（真实交互式收支柱/折线图 + 多色环形图 + 净资产面积折线图）
  function renderStats() {
    const sum = calcSummary();
    const assets = calcAssets();
    const container = document.getElementById('stats-root');
    if (!container) return;

    const catMap = {};
    sum.list.filter(x => x.type === 'expense').forEach(x => {
      catMap[x.catId] = (catMap[x.catId] || 0) + netExp(x);
    });
    const ranks = Object.keys(catMap).map(k => ({ catId: k, val: catMap[k] })).sort((a, b) => b.val - a.val);

    // 1. 趋势图数据
    const trendData = {
      expense: [
        { lbl: '7月', val: 3820 }, { lbl: '8月', val: 4190 }, { lbl: '9月', val: 3450 },
        { lbl: '10月', val: 5210 }, { lbl: '11月', val: 3980 }, { lbl: '12月', val: Math.round(sum.exp) }
      ],
      income: [
        { lbl: '7月', val: 16200 }, { lbl: '8月', val: 16500 }, { lbl: '9月', val: 17000 },
        { lbl: '10月', val: 18500 }, { lbl: '11月', val: 17200 }, { lbl: '12月', val: Math.round(sum.inc) }
      ],
      balance: [
        { lbl: '7月', val: 12380 }, { lbl: '8月', val: 12310 }, { lbl: '9月', val: 13550 },
        { lbl: '10月', val: 13290 }, { lbl: '11月', val: 13220 }, { lbl: '12月', val: Math.round(sum.inc - sum.exp) }
      ]
    }[state.statsMetric || 'expense'];

    const focusIdx = Math.min(5, Math.max(0, Number(state.statsBarIdx ?? 5)));
    const maxTrend = Math.max(...trendData.map(d => Math.abs(d.val)), 1);
    const avgTrend = Math.round(trendData.reduce((s, d) => s + d.val, 0) / trendData.length);
    const avgPct = Math.min(90, Math.max(10, Math.round((avgTrend / maxTrend) * 84)));

    let trendVisual = '';
    if (state.statsChartType === 'line') {
      const pts = trendData.map((d, i) => {
        const x = 18 + i * 56;
        const y = Math.round(86 - (Math.max(0, d.val) / maxTrend) * 66);
        return { x, y, lbl: d.lbl, val: d.val, idx: i };
      });
      const poly = pts.map(p => `${p.x},${p.y}`).join(' ');
      const area = `${pts[0].x},92 ` + poly + ` ${pts[pts.length-1].x},92`;
      const fp = pts[focusIdx];
      trendVisual = `
        <div class="svg-chart-wrap">
          <svg viewBox="0 0 320 112" width="100%" height="118">
            <line x1="10" y1="${Math.round(86 - avgPct * 0.72)}" x2="310" y2="${Math.round(86 - avgPct * 0.72)}" stroke="var(--muted)" stroke-opacity="0.35" stroke-dasharray="4 4" stroke-width="1"/>
            <polygon points="${area}" fill="var(--accent)" fill-opacity="0.14"/>
            <polyline points="${poly}" fill="none" stroke="var(--accent)" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round"/>
            ${pts.map(p => `
              <g data-sbar="${p.idx}" style="cursor:pointer;">
                <circle cx="${p.x}" cy="${p.y}" r="${p.idx===focusIdx?5:3.5}" fill="${p.idx===focusIdx?'var(--accent)':'var(--card)'}" stroke="var(--accent)" stroke-width="2"/>
                <text x="${p.x}" y="106" text-anchor="middle" font-size="11" fill="var(--muted)">${p.lbl}</text>
              </g>`).join('')}
            <text x="${fp.x}" y="${Math.max(12, fp.y - 10)}" text-anchor="middle" font-size="11" font-weight="700" fill="var(--accent-text)">${fp.val >= 1000 ? (fp.val/1000).toFixed(1)+'k' : fp.val}</text>
          </svg>
        </div>`;
    } else {
      trendVisual = `
        <div class="bar-chart">
          ${trendData.map((b, idx) => {
            const h = Math.max(16, Math.round((Math.max(0, b.val) / maxTrend) * 80));
            return `
              <button type="button" class="bar-col ${idx===focusIdx?'active':''}" data-sbar="${idx}">
                <span class="bar-val num-ui">${b.val >= 1000 ? (b.val/1000).toFixed(1)+'k' : b.val}</span>
                <div class="bar-rect" style="height:${h}px;"></div>
                <span class="bar-lbl">${b.lbl}</span>
              </button>`;
          }).join('')}
        </div>`;
    }

    // 2. 分类环形图（SVG Donut）
    const circ = 263.89;
    const ringColors = ['#D9643A', '#2563EB', '#1D8A5B', '#C7771A', '#6155D6', '#889695'];
    let accOffset = 0;
    const donutArcs = ranks.slice(0, 6).map((r, i) => {
      const ratio = sum.exp > 0 ? r.val / sum.exp : 0;
      const len = Math.max(2, ratio * circ);
      const col = findCat(r.catId, 'expense').fg || ringColors[i % ringColors.length];
      const arc = `<circle cx="60" cy="60" r="42" fill="none" stroke="${col}" stroke-width="14" stroke-dasharray="${len.toFixed(2)} ${circ}" stroke-dashoffset="-${accOffset.toFixed(2)}" transform="rotate(-90 60 60)"/>`;
      accOffset += len;
      return { arc, cat: findCat(r.catId, 'expense'), pct: Math.round(ratio * 100), val: r.val, col };
    });

    // 3. 资产趋势曲线
    const assetCurve = {
      net: 'M10,56 C55,50 96,44 142,46 C188,48 222,28 266,22',
      total: 'M10,52 C55,46 96,40 142,41 C188,43 222,24 266,18',
      debt: 'M10,28 C55,32 96,38 142,35 C188,40 222,48 266,52'
    }[state.assetTrendMetric || 'net'];
    const assetEndVal = state.assetTrendMetric === 'total' ? assets.total : (state.assetTrendMetric === 'debt' ? assets.debt : assets.net);

    container.innerHTML = `
      <div class="top-bar">
        <span class="page-title">多维统计</span>
        <div class="seg-mini">
          ${['week','month','year','all','range'].map(p => {
            const lbl = { week:'周', month:'月', year:'年', all:'全部', range:'范围' }[p];
            return `<button type="button" class="seg-mini-btn ${state.statsPeriod===p?'active':''}" data-sp="${p}">${lbl}</button>`;
          }).join('')}
        </div>
      </div>

      <div class="scroll-body">
        <!-- 图表 1：收支趋势图（柱/折可切） -->
        <div class="card">
          <div class="card-head-row">
            <div>
              <div class="card-t">1. 收支趋势图（${trendData[focusIdx].lbl} ${fmt(trendData[focusIdx].val)}）</div>
              <div class="card-sub">均值 <span class="num-ui">${fmt(avgTrend)}</span> · 点击节点切换周期</div>
            </div>
            <button type="button" class="chip-soft pressable" id="btn-chart-type">${state.statsChartType==='line'?'切柱状图':'切折线图'}</button>
          </div>
          <div class="seg-mini" style="align-self:flex-start;">
            <button type="button" class="seg-mini-btn ${state.statsMetric==='expense'?'active':''}" data-sm="expense">支出</button>
            <button type="button" class="seg-mini-btn ${state.statsMetric==='income'?'active':''}" data-sm="income">收入</button>
            <button type="button" class="seg-mini-btn ${state.statsMetric==='balance'?'active':''}" data-sm="balance">结余</button>
          </div>
          ${trendVisual}
        </div>

        <!-- 图表 2：分类环形图 + 排行下钻 -->
        <div class="card">
          <div class="card-head-row">
            <span class="card-t">2. 分类占比环形图</span>
            <span class="card-sub">${ranks.length} 个分类 · 点击可下钻</span>
          </div>
          <div class="donut-row">
            <div class="donut-box">
              <svg viewBox="0 0 120 120" width="116" height="116">
                <circle cx="60" cy="60" r="42" fill="none" stroke="var(--track)" stroke-width="14"/>
                ${donutArcs.map(a => a.arc).join('')}
              </svg>
              <div class="donut-center">
                <div style="font-size:11px;color:var(--muted);">净支出</div>
                <div class="num-ui" style="font-size:13px;">¥${Math.round(sum.exp).toLocaleString()}</div>
              </div>
            </div>
            <div class="donut-legend">
              ${donutArcs.slice(0, 4).map(a => `
                <button type="button" class="legend-item pressable" data-drill="${a.cat.id}">
                  <span class="legend-dot" style="background:${a.col};"></span>
                  <span style="flex:1;text-align:left;">${a.cat.name} ${a.pct}%</span>
                  <span class="num-ui">${fmt(a.val)}</span>
                </button>`).join('')}
            </div>
          </div>
          <div style="display:flex;flex-direction:column;gap:6px;padding-top:4px;border-top:1px solid var(--hairline);">
            ${ranks.map(r => {
              const cat = findCat(r.catId, 'expense');
              const pct = sum.exp > 0 ? Math.round((r.val / sum.exp) * 100) : 0;
              return `<button type="button" class="rank-item pressable" data-drill="${r.catId}">
                <div class="rank-top"><span>${cat.name} (${pct}%)</span><span class="num-ui">${fmt(r.val)} ›</span></div>
                <div class="prog-track" style="height:5px;"><div class="prog-fill" style="width:${pct}%;background:${cat.fg};"></div></div>
              </button>`;
            }).join('')}
          </div>
        </div>

        <!-- 图表 3：净资产趋势面积折线图 -->
        <div class="card">
          <div class="card-head-row">
            <div>
              <div class="card-t">3. 资产趋势（今日实线 / 未来虚线）</div>
              <div class="card-sub">当前估值 <strong class="num-ui">${fmt(assetEndVal)}</strong></div>
            </div>
            <div class="seg-mini">
              <button type="button" class="seg-mini-btn ${state.assetTrendMetric==='net'?'active':''}" data-atm="net">净资产</button>
              <button type="button" class="seg-mini-btn ${state.assetTrendMetric==='total'?'active':''}" data-atm="total">总资产</button>
              <button type="button" class="seg-mini-btn ${state.assetTrendMetric==='debt'?'active':''}" data-atm="debt">负债</button>
            </div>
          </div>
          <svg viewBox="0 0 320 74" width="100%" height="74">
            <path d="${assetCurve} L266,68 L10,68 Z" fill="var(--accent)" fill-opacity="0.14"/>
            <path d="${assetCurve}" fill="none" stroke="var(--accent)" stroke-width="2.5" stroke-linecap="round"/>
            <path d="M266,${state.assetTrendMetric==='debt'?52:(state.assetTrendMetric==='total'?18:22)} L310,${state.assetTrendMetric==='debt'?50:14}" fill="none" stroke="var(--accent)" stroke-width="2" stroke-dasharray="4 4"/>
            <circle cx="266" cy="${state.assetTrendMetric==='debt'?52:(state.assetTrendMetric==='total'?18:22)}" r="4" fill="var(--accent)"/>
          </svg>
        </div>

        <div class="card">
          <div class="card-head-row"><span class="card-t">4. 收支8指标 · 流转6指标 · 报销4指标</span><span class="chip-soft">7 卡片视图</span></div>
          <div class="grid-3">
            <div><div class="g-lbl">净支出</div><div class="g-val num-ui">${fmt(sum.exp)}</div></div>
            <div><div class="g-lbl">已扣退款</div><div class="g-val num-ui inc-txt">¥2.00</div></div>
            <div><div class="g-lbl">跨币流转</div><div class="g-val num-ui">¥467.20</div></div>
          </div>
        </div>
      </div>`;

    container.querySelectorAll('[data-sp]').forEach(b => b.addEventListener('click', () => { state.statsPeriod = b.dataset.sp; saveState(); renderStats(); }));
    container.querySelectorAll('[data-sm]').forEach(b => b.addEventListener('click', () => { state.statsMetric = b.dataset.sm; saveState(); renderStats(); }));
    container.querySelectorAll('[data-sbar]').forEach(b => b.addEventListener('click', () => { state.statsBarIdx = Number(b.dataset.sbar); saveState(); renderStats(); }));
    container.querySelectorAll('[data-atm]').forEach(b => b.addEventListener('click', () => { state.assetTrendMetric = b.dataset.atm; saveState(); renderStats(); }));
    document.getElementById('btn-chart-type').addEventListener('click', () => { state.statsChartType = state.statsChartType === 'line' ? 'bar' : 'line'; saveState(); renderStats(); });
    container.querySelectorAll('[data-drill]').forEach(b => b.addEventListener('click', () => {
      const cid = b.dataset.drill;
      const cat = findCat(cid, 'expense');
      const items = sum.list.filter(x => x.catId === cid && x.type === 'expense');
      openSheet(`
        <div class="sheet-head"><span class="sheet-title">${cat.name} · 净额明细</span><button type="button" class="sheet-close">关闭</button></div>
        ${items.map(e => `<div class="kv-row"><span>${esc(e.title)}${e.subCatName?' ('+esc(e.subCatName)+')':''}</span><span class="num-ui">-${fmt(netExp(e))}</span></div>`).join('')}`);
    }));
  }

  function renderAssets() {
    const assets = calcAssets();
    const container = document.getElementById('assets-root');
    if (!container) return;
    const mask = v => state.hideAssets ? '****' : fmt(v);

    let subBody = '';
    if (state.assetSubTab === 'accounts') {
      subBody = `
        <div class="card" style="padding:4px 14px;">
          ${state.accounts.map(a => {
            const sym = CURRENCIES[a.currency].sym;
            const cnyEquiv = a.currency === 'CNY' ? '' : ` (≈ ${fmt(a.balance * (state.rates[a.currency]||1))})`;
            const extra = a.dueDays ? `额度 ¥${a.limit.toLocaleString()} · ${a.dueDays}天后还款` : `${a.group} · ${a.currency}`;
            return `<div class="acc-item">
              <div><div class="acc-n">${esc(a.name)}</div><div class="acc-s">${extra}</div></div>
              <div class="num-ui acc-v">${state.hideAssets ? '****' : fmt(a.balance, sym) + cnyEquiv}</div>
            </div>`;
          }).join('')}
        </div>`;
    } else if (state.assetSubTab === 'inst') {
      subBody = state.installments.map(i => `
        <div class="card">
          <div class="card-head-row"><span class="card-t">${esc(i.title)}</span><span class="chip-soft">余 ${i.remain} 期</span></div>
          <div class="card-sub">${esc(i.account)} · ${esc(i.precision)}</div>
          <div class="sub-line num-ui">每期 ${fmt(i.perTerm)}${i.virtualDebt ? ' · 虚拟欠款 ¥' + i.virtualDebt : ''}${i.restoreCredit ? ' · 专项恢复 ¥' + i.restoreCredit : ''}</div>
        </div>`).join('');
    } else if (state.assetSubTab === 'rec') {
      subBody = state.recurringPlans.map(r => `
        <div class="card">
          <div class="card-head-row"><span class="card-t">${esc(r.title)}</span><span class="chip-soft">${r.paused ? '已暂停' : '前台生效'}</span></div>
          <div class="card-sub">${esc(r.rule)}</div>
          <div class="sub-line num-ui">每期 ${fmt(r.amount)} (${r.currency})</div>
        </div>`).join('');
    } else {
      const sum = calcSummary();
      subBody = `
        <div class="card">
          <div class="card-head-row"><span class="card-t">本月总预算（含上期结转）</span><span class="chip-soft num-ui">${sum.pct}%</span></div>
          <div class="prog-track"><div class="prog-fill" style="width:${sum.pct}%;"></div></div>
          <div class="sub-line num-ui">总可用 ${fmt(sum.availBudget)}（基础 ${fmt(sum.book.budget)} + 结转 ${fmt(sum.book.carryOver)}）</div>
        </div>
        ${state.savingsGoals.map(g => `
          <div class="card">
            <div class="card-head-row"><span class="card-t">${esc(g.name)}</span><span class="chip-soft num-ui">${Math.round(g.saved/g.target*100)}%</span></div>
            <div class="card-sub">虚拟存钱进度（不联动实际账户余额）</div>
            <div class="sub-line num-ui">${fmt(g.saved)} / ${fmt(g.target)}</div>
          </div>`).join('')}`;
    }

    container.innerHTML = `
      <div class="top-bar">
        <span class="page-title">资产与计划</span>
        <button type="button" class="q-chip pressable" data-action="currency">汇率 ${state.rates.USD.toFixed(2)}</button>
      </div>
      <div class="scroll-body">
        <div class="hero-card">
          <div class="hero-top">
            <div><div class="hero-lbl">净资产折合 (4 币种)</div><div class="hero-amt num">${mask(assets.net)}</div></div>
            <button type="button" class="q-chip pressable" id="btn-mask-assets" style="padding:0 12px;height:30px;">${state.hideAssets ? '显示' : '隐藏'}</button>
          </div>
          <div class="hero-foot">
            <span>总资产 <strong class="num-ui inc-txt">${mask(assets.total)}</strong></span>
            <span>总负债 <strong class="num-ui amt-exp">${mask(assets.debt)}</strong></span>
          </div>
        </div>

        <div class="seg-mini" style="width:100%;display:grid;grid-template-columns:repeat(4,1fr);">
          <button type="button" class="seg-mini-btn ${state.assetSubTab==='accounts'?'active':''}" data-as="accounts">账户借贷</button>
          <button type="button" class="seg-mini-btn ${state.assetSubTab==='inst'?'active':''}" data-as="inst">消费分期</button>
          <button type="button" class="seg-mini-btn ${state.assetSubTab==='rec'?'active':''}" data-as="rec">周期计划</button>
          <button type="button" class="seg-mini-btn ${state.assetSubTab==='plan'?'active':''}" data-as="plan">预算存钱</button>
        </div>
        ${subBody}
      </div>`;

    document.getElementById('btn-mask-assets').addEventListener('click', () => { state.hideAssets = !state.hideAssets; saveState(); renderAssets(); });
    container.querySelectorAll('[data-as]').forEach(b => b.addEventListener('click', () => { state.assetSubTab = b.dataset.as; saveState(); renderAssets(); }));
    container.querySelectorAll('[data-action]').forEach(b => b.addEventListener('click', () => handleAction(b.dataset.action)));
  }

  function renderMine() {
    const container = document.getElementById('mine-root');
    if (!container) return;
    const groupsHtml = SETTINGS_GROUPS.map(g => `
      <div class="set-group-lbl">${g.group}</div>
      <div class="card" style="padding:2px 14px;">
        ${g.rows.map(r => `
          <button type="button" class="set-row pressable" data-set-act="${r.action}">
            <span class="set-t">${r.title}</span>
            <span class="set-r">${r.tag} ›</span>
          </button>`).join('')}
      </div>`).join('');

    container.innerHTML = `
      <div class="top-bar">
        <span class="page-title">设置（全量 31 项）</span>
        <span class="chip-soft">Schema 44</span>
      </div>
      <div class="scroll-body">${groupsHtml}</div>`;

    container.querySelectorAll('[data-set-act]').forEach(b => b.addEventListener('click', () => handleAction(b.dataset.setAct)));
  }

  const backdrop = document.getElementById('sheet-backdrop');
  const panel = document.getElementById('sheet-panel');
  function openSheet(html) {
    panel.innerHTML = `<div class="sheet-handle"></div>${html}`;
    backdrop.classList.add('open');
    const c = panel.querySelector('.sheet-close');
    if (c) c.addEventListener('click', () => backdrop.classList.remove('open'));
  }
  function closeSheet() { backdrop.classList.remove('open'); }
  backdrop.addEventListener('click', e => { if (e.target === backdrop) closeSheet(); });

  // 自定义分类与二级分类管理抽屉
  let mgrKind = 'expense', mgrSwatchIdx = 0, mgrIconIdx = 9;
  function openCategoryManager(presetParentId) {
    const cats = state.categories[mgrKind];
    const parentOpts = `<option value="">作为新的一级分类</option>` + cats.map(c => `<option value="${c.id}" ${presetParentId===c.id?'selected':''}>归属一级「${esc(c.name)}」下（二级分类）</option>`).join('');

    openSheet(`
      <div class="sheet-head"><span class="sheet-title">自定义分类与二级管理</span><button type="button" class="sheet-close">关闭</button></div>
      <div class="seg-mini" style="align-self:flex-start;">
        <button type="button" class="seg-mini-btn ${mgrKind==='expense'?'active':''}" data-mk="expense">支出分类</button>
        <button type="button" class="seg-mini-btn ${mgrKind==='income'?'active':''}" data-mk="income">收入分类</button>
      </div>
      <div class="box-soft" style="display:flex;flex-direction:column;gap:8px;">
        <div class="card-t">新建自定义分类</div>
        <input type="text" class="mini-input" id="cat-new-name" placeholder="输入分类名称（如：宠物 / 咖啡豆）" />
        <select class="mini-input" id="cat-parent-sel">${parentOpts}</select>
        <div style="display:flex;align-items:center;justify-content:space-between;">
          <span class="card-sub">配色</span>
          <div style="display:flex;gap:6px;">
            ${SWATCHES.map((s, i) => `<button type="button" data-msw="${i}" style="width:24px;height:24px;border-radius:50%;background:${s.fg};border:2px solid ${mgrSwatchIdx===i?'var(--text)':'transparent'};"></button>`).join('')}
          </div>
        </div>
        <div style="display:flex;align-items:center;justify-content:space-between;">
          <span class="card-sub">图标</span>
          <div style="display:flex;gap:6px;">
            ${[0,1,4,8,9,10].map(idx => `<button type="button" data-mic="${idx}" style="width:30px;height:30px;border-radius:50%;background:${SWATCHES[mgrSwatchIdx].bg};color:${SWATCHES[mgrSwatchIdx].fg};border:2px solid ${mgrIconIdx===idx?'var(--accent)':'transparent'};display:flex;align-items:center;justify-content:center;">
              <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2">${ICON_POOL[idx].svg}</svg>
            </button>`).join('')}
          </div>
        </div>
        <button type="button" class="btn-primary pressable" id="btn-add-custom-cat">添加到分类库</button>
      </div>
      <div class="set-group-lbl" style="padding-left:0;">当前两级分类树（共 ${cats.length} 个一级）</div>
      <div style="display:flex;flex-direction:column;gap:8px;">
        ${cats.map(c => `
          <div class="box-soft" style="padding:10px 12px;">
            <div style="display:flex;align-items:center;gap:8px;">
              <span style="width:26px;height:26px;border-radius:50%;background:${c.bg};color:${c.fg};display:inline-flex;align-items:center;justify-content:center;">
                <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2">${c.svg}</svg>
              </span>
              <strong style="font-size:13px;">${esc(c.name)}</strong>
              <span class="card-sub">${(c.children||[]).length > 0 ? (c.children.length + ' 个二级') : '无二级'}</span>
            </div>
            ${(c.children||[]).length > 0 ? `<div style="display:flex;flex-wrap:wrap;gap:6px;margin-top:8px;">${c.children.map(ch => `<span class="chip-soft">${esc(ch.name)}</span>`).join('')}</div>` : ''}
          </div>`).join('')}
      </div>`);

    panel.querySelectorAll('[data-mk]').forEach(b => b.addEventListener('click', () => { mgrKind = b.dataset.mk; openCategoryManager(); }));
    panel.querySelectorAll('[data-msw]').forEach(b => b.addEventListener('click', () => { mgrSwatchIdx = Number(b.dataset.msw); openCategoryManager(document.getElementById('cat-parent-sel').value); }));
    panel.querySelectorAll('[data-mic]').forEach(b => b.addEventListener('click', () => { mgrIconIdx = Number(b.dataset.mic); openCategoryManager(document.getElementById('cat-parent-sel').value); }));
    document.getElementById('btn-add-custom-cat').addEventListener('click', () => {
      const name = document.getElementById('cat-new-name').value.trim();
      if (!name) { showToast('请输入分类名称'); return; }
      const parentId = document.getElementById('cat-parent-sel').value;
      if (parentId) {
        const p = state.categories[mgrKind].find(x => x.id === parentId);
        if (p) {
          if (!p.children) p.children = [];
          const cid = 'sub_' + Date.now();
          p.children.push({ id: cid, name });
          rec.type = mgrKind; rec.catId = p.id; rec.subCatId = cid;
        }
      } else {
        const sw = SWATCHES[mgrSwatchIdx];
        const nid = 'cat_' + Date.now();
        state.categories[mgrKind].push({ id: nid, name, bg: sw.bg, fg: sw.fg, svg: ICON_POOL[mgrIconIdx].svg, children: [] });
        rec.type = mgrKind; rec.catId = nid; rec.subCatId = null;
      }
      saveState();
      openCategoryManager();
      if (document.getElementById('record-overlay').classList.contains('open')) renderRec();
      showToast('已添加自定义分类：' + name);
    });
  }

  function openCurrencySheet() {
    openSheet(`
      <div class="sheet-head"><span class="sheet-title">多币种与自定义汇率</span><button type="button" class="sheet-close">关闭</button></div>
      <div class="card-sub">支持 CNY / USD / HKD / GBP，修改自定义汇率仅影响新记账与资产估值。</div>
      ${['USD','HKD','GBP'].map(code => `
        <div class="kv-row">
          <span>1 ${code} (${CURRENCIES[code].name}) =</span>
          <div style="display:flex;gap:6px;align-items:center;">
            <input type="number" step="0.01" class="mini-input num-ui" id="rate-${code}" value="${state.rates[code].toFixed(2)}" />
            <span>CNY</span>
          </div>
        </div>`).join('')}
      <button type="button" class="btn-primary pressable" id="btn-save-rates">保存自定义汇率</button>`);
    document.getElementById('btn-save-rates').addEventListener('click', () => {
      ['USD','HKD','GBP'].forEach(c => {
        const v = parseFloat(document.getElementById('rate-' + c).value);
        if (!isNaN(v) && v > 0) state.rates[c] = v;
      });
      saveState(); closeSheet(); renderAll(); showToast('4 币种汇率已更新');
    });
  }

  function openImportSheet() {
    openSheet(`
      <div class="sheet-head"><span class="sheet-title">账单导入与历史（Phase 1）</span><button type="button" class="sheet-close">关闭</button></div>
      <div class="box-soft">
        <div class="card-t">微信账单 CSV 导入（GB18030 / UTF-8）</div>
        <div class="card-sub">自动识别转账与单号去重，尾号防歧义，退款支持手工绑定原消费。</div>
        <button type="button" class="btn-primary pressable" id="sim-wechat-imp" style="margin-top:8px;width:100%;">预览并导入 12 月微信样本（+2 笔 / 跳过 4 笔）</button>
      </div>
      <div class="box-soft">
        <div class="card-t">标准模板 CSV / 单表 XLSX 导入</div>
        <div class="card-sub">严格 10 列 + 可选账单 ID 跨批关联退款，零容忍整批阻断重复。</div>
        <button type="button" class="btn-soft pressable" id="sim-tpl-imp" style="margin-top:8px;width:100%;">导入模板样本（+1 笔）</button>
      </div>
      <div class="set-group-lbl" style="padding-left:0;">最近导入批次</div>
      ${state.importHistory.map(h => `
        <div class="kv-row">
          <div><div style="font-weight:600;font-size:13px;">${esc(h.file)}</div><div class="card-sub">${h.source} · ${h.date}</div></div>
          <span class="chip-soft">+${h.added} / 跳${h.skipped}</span>
        </div>`).join('')}`);
    document.getElementById('sim-wechat-imp').addEventListener('click', () => {
      state.entries.unshift(
        { id: 'tx_' + Date.now(), bookId: 'book_main', date: '2026-12-07', type: 'expense', catId: 'shop', subCatName: '日用百货', title: '山姆会员店采购', accountId: 'acc_cmb', currency: 'CNY', amount: 268.00, refunded: 0, reimbStatus: 'none', badge: '微信导入' },
        { id: 'tx_' + (Date.now()+1), bookId: 'book_main', date: '2026-12-07', type: 'expense', catId: 'transit', subCatName: '网约车', title: '滴滴快车', accountId: 'acc_cmb', currency: 'CNY', amount: 24.50, refunded: 0, reimbStatus: 'none', badge: '微信导入' }
      );
      state.importHistory.unshift({ id: 'ih_' + Date.now(), file: '微信_新增样本.csv', source: '微信 CSV', added: 2, skipped: 4, date: '2026-12-07' });
      saveState(); closeSheet(); renderAll(); showToast('微信 CSV 已导入 2 笔，跳过 4 笔重复');
    });
    document.getElementById('sim-tpl-imp').addEventListener('click', () => {
      state.entries.unshift({ id: 'tx_' + Date.now(), bookId: 'book_main', date: '2026-12-07', type: 'expense', catId: 'office', subCatName: '耗材文具', title: '打印机碳粉', accountId: 'acc_cmb', currency: 'CNY', amount: 88.00, refunded: 0, reimbStatus: 'none', badge: '模板导入' });
      saveState(); closeSheet(); renderAll(); showToast('模板导入完成：新增 1 笔');
    });
  }

  function openOCRSheet() {
    openSheet(`
      <div class="sheet-head"><span class="sheet-title">本机 Vision OCR 截图导入</span><button type="button" class="sheet-close">关闭</button></div>
      <div class="card-sub">支持最多 12 张截图串行离线识别，支持单图多笔、外币折算与不可识别图手动补录。</div>
      ${state.ocrQueue.map(o => `
        <div class="box-soft">
          <div class="card-head-row"><span class="card-t">${esc(o.file)}</span><span class="chip-soft">${o.imported ? '已入账' : o.status}</span></div>
          ${o.bills.length > 0 ? o.bills.map(b => `
            <div class="kv-row" style="padding:6px 0;">
              <span>${esc(b.title)}</span>
              <span class="num-ui">${fmt(b.amount, CURRENCIES[b.currency].sym)}${b.currency !== 'CNY' ? ' (≈ ¥' + (b.amount * state.rates[b.currency]).toFixed(2) + ')' : ''}</span>
            </div>`).join('') : '<div class="card-sub">未识别出标准金额字段，可手动补录 1 笔。</div>'}
          ${o.imported ? '' : `<button type="button" class="btn-primary pressable" data-ocr-commit="${o.id}" style="margin-top:8px;width:100%;height:34px;font-size:12px;">${o.bills.length > 0 ? '核对并全部入账' : '手动补录入账（¥35.00）'}</button>`}
        </div>`).join('')}`);
    panel.querySelectorAll('[data-ocr-commit]').forEach(btn => {
      btn.addEventListener('click', () => {
        const o = state.ocrQueue.find(x => x.id === btn.dataset.ocrCommit);
        if (!o || o.imported) return;
        if (o.bills.length > 0) {
          o.bills.forEach((b, idx) => {
            const cny = b.currency === 'CNY' ? b.amount : Number((b.amount * state.rates[b.currency]).toFixed(2));
            state.entries.unshift({
              id: 'tx_ocr_' + Date.now() + idx, bookId: 'book_main', date: '2026-12-07', type: 'expense', catId: b.catId,
              title: b.title, accountId: b.currency === 'USD' ? 'acc_usd' : 'acc_cmb', currency: b.currency,
              amount: cny, origAmount: b.amount, refunded: 0, reimbStatus: 'none', badge: 'OCR识别'
            });
          });
        } else {
          state.entries.unshift({ id: 'tx_ocr_' + Date.now(), bookId: 'book_main', date: '2026-12-07', type: 'expense', catId: 'other', title: '小票手动补录', accountId: 'acc_cash', currency: 'CNY', amount: 35.00, refunded: 0, reimbStatus: 'none', badge: 'OCR补录' });
        }
        o.imported = true; saveState(); openOCRSheet(); renderAll(); showToast('OCR 识别账单已入账');
      });
    });
  }

  function openEntryDetail(id) {
    const item = state.entries.find(e => e.id === id);
    if (!item) return;
    const acc = getAcc(item.accountId);
    const cat = findCat(item.catId, item.type);
    openSheet(`
      <div class="sheet-head"><span class="sheet-title">账单详情</span><button type="button" class="sheet-close">关闭</button></div>
      <div class="kv-row"><span>标题 / 分类</span><strong>${esc(item.title)} · ${esc(cat.name)}${item.subCatName ? '/' + esc(item.subCatName) : ''}</strong></div>
      <div class="kv-row"><span>原始 / 净计入金额</span><span class="num-ui">${fmt(item.amount)} / <strong>${fmt(netExp(item))}</strong></span></div>
      <div class="kv-row"><span>账户</span><span>${esc(acc.name)}${item.toAccountId ? ' → ' + esc(getAcc(item.toAccountId).name) : ''}</span></div>
      ${item.refunded > 0 ? `<div class="kv-row"><span>已退回</span><span class="num-ui inc-txt">-${fmt(item.refunded)}</span></div>` : ''}
      ${item.rate ? `<div class="kv-row"><span>生效汇率快照</span><span class="num-ui">1 ${item.currency} = ${item.rate} CNY</span></div>` : ''}
      ${item.instMeta ? `<div class="kv-row"><span>分期本息拆解</span><span>${esc(item.instMeta)}</span></div>` : ''}
      ${item.split ? `<div class="kv-row"><span>组合付款</span><span>${esc(item.split)}</span></div>` : ''}
      <div style="display:flex;gap:8px;margin-top:6px;">
        ${item.type === 'expense' ? `<button type="button" class="btn-soft pressable" id="det-refund" style="flex:1;">退回 ¥5.00</button>` : ''}
        <button type="button" class="btn-primary pressable" id="det-del" style="flex:1;background:var(--danger);">删除</button>
      </div>`);
    const refBtn = document.getElementById('det-refund');
    if (refBtn) refBtn.addEventListener('click', () => {
      if (netExp(item) < 5) { showToast('退款不可超剩余净额'); return; }
      item.refunded = Number((Number(item.refunded||0) + 5).toFixed(2));
      item.badge = '已退 ' + fmt(item.refunded);
      saveState(); closeSheet(); renderAll(); showToast('已记录退款 ¥5.00');
    });
    document.getElementById('det-del').addEventListener('click', () => {
      state.entries = state.entries.filter(e => e.id !== item.id);
      saveState(); closeSheet(); renderAll(); showToast('已删除该笔账单');
    });
  }

  function openAppearanceSheet() {
    openSheet(`
      <div class="sheet-head"><span class="sheet-title">外观、主题配色与夜间模式</span><button type="button" class="sheet-close">关闭</button></div>
      <div class="card-sub">浅色 / 夜间模式（支持方案 A 实时切换）</div>
      <div style="display:grid;grid-template-columns:1fr 1fr;gap:8px;">
        <button type="button" class="q-chip ${state.theme==='light'?'primary':''}" data-set-theme="light">浅色日常模式</button>
        <button type="button" class="q-chip ${state.theme==='dark'?'primary':''}" data-set-theme="dark">深色夜间模式</button>
      </div>
      <div class="set-group-lbl" style="padding-left:0;">4 套主题配色家族</div>
      <div style="display:grid;grid-template-columns:1fr 1fr;gap:8px;">
        ${PALETTES.map(p => `<button type="button" class="q-chip ${state.palette===p.id?'primary':''}" data-set-pal="${p.id}" style="gap:6px;">
          <span style="width:10px;height:10px;border-radius:50%;background:${p.swatch};border:1px solid rgba(255,255,255,0.5);"></span>
          <span>${p.name}</span>
        </button>`).join('')}
      </div>
      <div class="set-group-lbl" style="padding-left:0;">3 套收支语义配色</div>
      <div style="display:grid;grid-template-columns:repeat(3,1fr);gap:8px;">
        <button type="button" class="q-chip ${state.colorMode===0?'primary':''}" data-cm="0">红支绿收</button>
        <button type="button" class="q-chip ${state.colorMode===1?'primary':''}" data-cm="1">绿支红收</button>
        <button type="button" class="q-chip ${state.colorMode===2?'primary':''}" data-cm="2">橙支蓝收</button>
      </div>
      <div class="set-group-lbl" style="padding-left:0;">8 种记账数字字体</div>
      <div style="display:grid;grid-template-columns:1fr 1fr;gap:8px;">
        ${FONTS.map(f => `<button type="button" class="q-chip ${state.fontId===f.id?'primary':''}" data-fid="${f.id}">${f.label}</button>`).join('')}
      </div>`);

    panel.querySelectorAll('[data-set-theme]').forEach(b => b.addEventListener('click', () => {
      state.theme = b.dataset.setTheme; applyVisualTheme(); saveState(); openAppearanceSheet(); renderAll();
    }));
    panel.querySelectorAll('[data-set-pal]').forEach(b => b.addEventListener('click', () => {
      state.palette = b.dataset.setPal; applyVisualTheme(); saveState(); openAppearanceSheet(); renderAll();
    }));
    panel.querySelectorAll('[data-cm]').forEach(b => b.addEventListener('click', () => {
      state.colorMode = Number(b.dataset.cm); applyVisualTheme(); saveState(); openAppearanceSheet(); renderAll();
    }));
    panel.querySelectorAll('[data-fid]').forEach(b => b.addEventListener('click', () => {
      state.fontId = b.dataset.fid; saveState(); openAppearanceSheet(); showToast('数字字体已切换为 ' + state.fontId);
    }));
  }

  function handleAction(act) {
    if (act === 'record') { openRecordSheet(); return; }
    if (act === 'ocr') { openOCRSheet(); return; }
    if (act === 'import') { openImportSheet(); return; }
    if (act === 'currency') { openCurrencySheet(); return; }
    if (act === 'cats') { openCategoryManager(); return; }
    if (act === 'appearance') { openAppearanceSheet(); return; }
    if (act === 'ai') { document.getElementById('ai-overlay').classList.add('open'); return; }
    if (act === 'switch_wallet') { state.walletCardIdx = state.walletCardIdx === 0 ? 1 : 0; saveState(); renderLedger(); return; }
    if (act === 'tab_stats') { state.activeTab = 'stats'; saveState(); renderAll(); return; }
    if (act === 'tab_assets_rec') { state.activeTab = 'assets'; state.assetSubTab = 'rec'; saveState(); renderAll(); return; }
    if (act === 'tab_assets_inst') { state.activeTab = 'assets'; state.assetSubTab = 'inst'; saveState(); renderAll(); return; }
    if (act === 'tab_assets_sav') { state.activeTab = 'assets'; state.assetSubTab = 'plan'; saveState(); renderAll(); return; }
    if (act === 'books') {
      openSheet(`
        <div class="sheet-head"><span class="sheet-title">多账本切换（含 9 套预设模板）</span><button type="button" class="sheet-close">关闭</button></div>
        ${state.books.map(b => `<button type="button" class="set-row" data-bk="${b.id}"><span>${esc(b.name)}（${b.preset}）</span><span class="set-r">${b.id===state.activeBookId?'当前使用':'切换 ›'}</span></button>`).join('')}`);
      panel.querySelectorAll('[data-bk]').forEach(b => b.addEventListener('click', () => { state.activeBookId = b.dataset.bk; saveState(); closeSheet(); renderAll(); }));
      return;
    }
    if (act === 'todo') {
      openSheet(`
        <div class="sheet-head"><span class="sheet-title">待办与漏期周期确认</span><button type="button" class="sheet-close">关闭</button></div>
        ${state.overdueRecurring.length === 0 ? '<div class="card-sub">暂无漏期周期与待办。</div>' : state.overdueRecurring.map(r => `
          <div class="kv-row">
            <div><div style="font-weight:600;">${esc(r.title)}</div><div class="card-sub">应记日 ${r.due} · ¥${r.amount.toFixed(2)}</div></div>
            <button type="button" class="btn-soft" data-ok-rec="${r.id}">确认入账</button>
          </div>`).join('')}`);
      panel.querySelectorAll('[data-ok-rec]').forEach(b => b.addEventListener('click', () => {
        const r = state.overdueRecurring.find(x => x.id === b.dataset.okRec);
        if (!r) return;
        state.entries.unshift({ id: 'tx_' + Date.now(), bookId: 'book_main', date: '2026-12-07', type: 'expense', catId: r.catId, title: r.title, accountId: 'acc_cmb', currency: 'CNY', amount: r.amount, refunded: 0, reimbStatus: 'none', badge: '周期确认' });
        state.overdueRecurring = state.overdueRecurring.filter(x => x.id !== r.id);
        saveState(); closeSheet(); renderAll(); showToast('已确认周期入账：' + r.title);
      }));
      return;
    }
    if (act === 'search') {
      openSheet(`
        <div class="sheet-head"><span class="sheet-title">多维搜索（12 汇总卡 + 13 快捷词）</span><button type="button" class="sheet-close">关闭</button></div>
        <input type="text" class="mini-input" style="width:100%;" id="s-kw" placeholder="搜索分类、账户、备注或精确金额..." />
        <div id="s-out" style="max-height:260px;overflow-y:auto;"></div>`);
      const renderS = kw => {
        const rows = state.entries.filter(e => !kw || e.title.includes(kw) || String(e.amount).includes(kw) || (e.subCatName||'').includes(kw));
        document.getElementById('s-out').innerHTML = rows.map(r => `<div class="kv-row"><span>${esc(r.title)}</span><span class="num-ui">${fmt(netExp(r))}</span></div>`).join('');
      };
      renderS('');
      document.getElementById('s-kw').addEventListener('input', e => renderS(e.target.value.trim()));
      return;
    }
    if (act === 'excel') { showToast('已生成 3 表只读快照 Excel（流水25列 / 账户8列 / 账本4列）'); return; }
    if (act === 'backup') { showToast('v3 完整备份包预检通过：0 缺失引用 · 含附件与偏好'); return; }
    if (act.startsWith('readonly_')) { showToast('该能力已规划至安全/同步阶段（当前为本地只读占位）'); return; }
    showToast('已打开对应模块（完整规则对齐 Mac Schema 44）');
  }

  let rec = { type: 'expense', catId: 'food', subCatId: null, accountId: 'acc_cmb', currency: 'CNY', expr: '0' };
  function evalExpr(s) {
    const m = s.replace(/[^0-9+\-.]/g, '').match(/[+-]?[0-9]*\.?[0-9]+/g);
    return m ? m.reduce((a, b) => a + parseFloat(b || 0), 0) : 0;
  }
  function openRecordSheet() {
    rec = { type: 'expense', catId: 'food', subCatId: null, accountId: 'acc_cmb', currency: 'CNY', expr: '0' };
    document.getElementById('rec-note').value = '';
    document.getElementById('record-overlay').classList.add('open');
    renderRec();
  }
  function renderRec() {
    document.querySelectorAll('#rec-type-seg .seg-mini-btn').forEach(b => b.classList.toggle('active', b.dataset.rt === rec.type));
    const grid = document.getElementById('rec-grid');
    const cats = state.categories[rec.type] || [];
    if (rec.type === 'transfer') {
      grid.innerHTML = `<div class="box-soft" style="grid-column:span 5;"><div class="card-t">跨账户 / 跨币种转账</div><div class="card-sub" style="margin-top:4px;">支持 CNY ↔ USD/HKD/GBP 与 HKD 还人民币信用卡。</div></div>`;
    } else {
      if (!cats.some(x => x.id === rec.catId)) { rec.catId = cats[0].id; rec.subCatId = null; }
      const activeParent = cats.find(x => x.id === rec.catId);
      const children = (activeParent && activeParent.children) || [];

      const subStripHtml = children.length > 0 ? `
        <div class="subcat-strip" style="grid-column:span 5;">
          <button type="button" class="subcat-pill ${rec.subCatId===null?'active':''}" data-rsub="">不细分 (${esc(activeParent.name)})</button>
          ${children.map(ch => `<button type="button" class="subcat-pill ${rec.subCatId===ch.id?'active':''}" data-rsub="${ch.id}">${esc(ch.name)}</button>`).join('')}
          <button type="button" class="subcat-pill" id="btn-add-sub-quick">+ 加二级</button>
        </div>` : '';

      grid.innerHTML = cats.map(c => {
        const hasSub = (c.children || []).length > 0;
        return `
          <button type="button" class="cat-cell ${rec.catId===c.id?'active':''}" data-rc="${c.id}">
            <div class="cat-circle" style="background:${c.bg};color:${c.fg};position:relative;">
              <svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round">${c.svg}</svg>
              ${hasSub ? '<span class="sub-dot-badge">…</span>' : ''}
            </div>
            <span class="cat-cell-name">${esc(c.name)}</span>
          </button>`;
      }).join('') + `
        <button type="button" class="cat-cell" id="btn-open-cat-mgr">
          <div class="cat-circle" style="background:var(--soft);color:var(--accent-text);border:1.5px dashed var(--accent);">
            <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2"><path d="M12 5v14"/><path d="M5 12h14"/></svg>
          </div>
          <span class="cat-cell-name">自定义</span>
        </button>` + subStripHtml;

      grid.querySelectorAll('[data-rc]').forEach(b => b.addEventListener('click', () => {
        rec.catId = b.dataset.rc; rec.subCatId = null; renderRec();
      }));
      grid.querySelectorAll('[data-rsub]').forEach(b => b.addEventListener('click', () => {
        rec.subCatId = b.dataset.rsub || null; renderRec();
      }));
      const mgrBtn = document.getElementById('btn-open-cat-mgr');
      if (mgrBtn) mgrBtn.addEventListener('click', () => { mgrKind = rec.type; openCategoryManager(); });
      const addSubBtn = document.getElementById('btn-add-sub-quick');
      if (addSubBtn) addSubBtn.addEventListener('click', () => { mgrKind = rec.type; openCategoryManager(rec.catId); });
    }
    const val = evalExpr(rec.expr);
    const sym = CURRENCIES[rec.currency].sym;
    document.getElementById('rec-expr').textContent = rec.expr === '0' ? '0.00' : rec.expr;
    document.getElementById('rec-hint').textContent = rec.currency === 'CNY'
      ? `= ¥${val.toFixed(2)}`
      : `${sym}${val.toFixed(2)} ≈ ¥${(val * (state.rates[rec.currency]||1)).toFixed(2)} (@${state.rates[rec.currency]})`;
    document.getElementById('chip-cur').textContent = rec.currency;
    document.getElementById('chip-acc').textContent = getAcc(rec.accountId).name;
  }

  function commitRec(keep) {
    const val = Number(evalExpr(rec.expr).toFixed(2));
    if (isNaN(val) || val <= 0) { showToast('请输入大于 0 的金额'); return; }
    const cat = findCat(rec.catId, rec.type);
    const subObj = (cat.children || []).find(ch => ch.id === rec.subCatId);
    const note = document.getElementById('rec-note').value.trim();
    const rate = state.rates[rec.currency] || 1;
    const cnyVal = Number((val * rate).toFixed(2));
    state.entries.unshift({
      id: 'tx_' + Date.now(),
      bookId: state.activeBookId,
      date: '2026-12-07',
      type: rec.type,
      catId: rec.type === 'transfer' ? 'fx' : rec.catId,
      subCatName: subObj ? subObj.name : undefined,
      title: note || (subObj ? subObj.name : cat.name),
      accountId: rec.accountId,
      toAccountId: rec.type === 'transfer' ? 'acc_usd' : undefined,
      currency: rec.currency,
      amount: cnyVal,
      origAmount: val,
      rate: rec.currency === 'CNY' ? undefined : rate,
      refunded: 0,
      reimbStatus: 'none',
      badge: rec.currency === 'CNY' ? '' : `${rec.currency} @ ${rate}`
    });
    saveState();
    if (keep) {
      rec.expr = '0'; document.getElementById('rec-note').value = ''; renderRec(); renderLedger();
      showToast('已入账：' + (note || (subObj ? subObj.name : cat.name)));
    } else {
      document.getElementById('record-overlay').classList.remove('open');
      state.activeTab = 'ledger';
      renderAll();
      showToast(`已入账：${note || (subObj ? subObj.name : cat.name)} ${fmt(val, CURRENCIES[rec.currency].sym)}`);
    }
  }

  function renderAll() {
    applyVisualTheme();
    document.querySelectorAll('.lg-tab').forEach(b => b.classList.toggle('active', b.dataset.tab === state.activeTab));
    document.querySelectorAll('.tab-view').forEach(v => v.classList.toggle('active', v.id === 'view-' + state.activeTab));
    if (state.activeTab === 'ledger') renderLedger();
    if (state.activeTab === 'stats') renderStats();
    if (state.activeTab === 'assets') renderAssets();
    if (state.activeTab === 'mine') renderMine();
  }

  function bindGlobal() {
    document.querySelectorAll('.lg-tab').forEach(b => b.addEventListener('click', () => { state.activeTab = b.dataset.tab; saveState(); renderAll(); }));
    const aiBtn = document.getElementById('btn-ai-fab');
    if (aiBtn) aiBtn.addEventListener('click', () => document.getElementById('ai-overlay').classList.add('open'));
    const aiClose = document.getElementById('btn-ai-close');
    if (aiClose) aiClose.addEventListener('click', () => document.getElementById('ai-overlay').classList.remove('open'));
    const recClose = document.getElementById('btn-rec-close');
    if (recClose) recClose.addEventListener('click', () => document.getElementById('record-overlay').classList.remove('open'));
    document.querySelectorAll('#rec-type-seg .seg-mini-btn').forEach(b => b.addEventListener('click', () => { rec.type = b.dataset.rt; renderRec(); }));
    document.getElementById('chip-cur').addEventListener('click', () => {
      const order = ['CNY','USD','HKD','GBP'];
      rec.currency = order[(order.indexOf(rec.currency)+1)%order.length];
      renderRec();
    });
    document.getElementById('chip-acc').addEventListener('click', () => {
      const pool = ['acc_cmb','acc_cash','acc_usd','acc_hkd','acc_credit'];
      rec.accountId = pool[(pool.indexOf(rec.accountId)+1)%pool.length];
      renderRec();
    });
    document.querySelectorAll('.keypad .key[data-k]').forEach(k => k.addEventListener('click', () => {
      const key = k.dataset.k;
      if (key === 'back') rec.expr = rec.expr.length <= 1 ? '0' : rec.expr.slice(0,-1);
      else if (key === '+' || key === '-') { if (!/[+-]$/.test(rec.expr)) rec.expr += key; }
      else if (key === '.') { if (!rec.expr.split(/[+-]/).pop().includes('.')) rec.expr += '.'; }
      else rec.expr = rec.expr === '0' ? key : (rec.expr.length < 14 ? rec.expr + key : rec.expr);
      renderRec();
    }));
    document.getElementById('btn-rec-more-save').addEventListener('click', () => commitRec(true));
    document.getElementById('btn-rec-done').addEventListener('click', () => commitRec(false));
    const resetBtn = document.getElementById('outer-reset-btn');
    if (resetBtn) resetBtn.addEventListener('click', () => { state = defaultState(); saveState(); renderAll(); showToast('已重置演示数据'); });
    const outerThemeBtn = document.getElementById('outer-theme-btn');
    if (outerThemeBtn) outerThemeBtn.addEventListener('click', () => { state.theme = state.theme === 'dark' ? 'light' : 'dark'; saveState(); renderAll(); });
    document.querySelectorAll('[data-outer-pal]').forEach(b => b.addEventListener('click', () => { state.palette = b.dataset.outerPal; saveState(); renderAll(); }));
  }

  window.addEventListener('DOMContentLoaded', () => { bindGlobal(); renderAll(); });
})();
