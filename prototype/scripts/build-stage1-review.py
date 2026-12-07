"""Build a local review artifact from already-safe screenshots at native dimensions."""
from pathlib import Path
from datetime import datetime
import hashlib
import json
import re
import subprocess

project = Path(__file__).resolve().parents[1]
output = project.parent / 'visual-baseline/run-20261112'
compare = project / '.build/compare-ui'
assert compare.is_file(), 'Build the existing compare-ui utility first'

pairs = []
def add(key, title, theme, reference, candidate, note=''):
    pairs.append(dict(key=key, title=title, theme=theme, reference=reference, candidate=candidate, note=note))

for theme in ['light', 'dark']:
    refs = {
        'expense': 'icost-expense-clothes-light-current-final-safe.png' if theme == 'light' else 'icost-expense-dark-today-native1x-safe.png',
        'income': f'icost-income-{theme}-current-final-safe.png' if theme == 'light' else 'icost-income-dark-today-native1x-safe.png',
        'transfer': 'icost-transfer-light-current-final-safe.png' if theme == 'light' else 'icost-transfer-dark-today-native1x-safe.png',
        'home': 'icost-home-light-current-final-safe.png' if theme == 'light' else 'icost-home-dark-final-verified-safe.png',
        'detail': 'icost-detail-light-current-final-safe.png' if theme == 'light' else 'icost-detail-dark-latest-native1x-safe.png',
        'date': 'icost-date-light-current-final-safe.png' if theme == 'light' else 'icost-date-dark-native1x-safe.png',
        'month': f'icost-home-month-picker-{theme}-final-safe.png',
        'empty': f'icost-home-empty-month-{theme}-safe.png',
    }
    names = dict(expense='支出', income='收入', transfer='转账', home='首页', detail='账单详情', date='日期滚轮', month='月份网格', empty='空月首页')
    for key, ref in refs.items():
        own = f'final-{theme}-' + {'home':'home-safe.png', 'month':'home-month-picker-safe.png', 'empty':'home-empty-month-safe.png'}.get(key, key+'.jpg')
        note = ''
        if key == 'expense': note = '浅色选择服饰，深色选择餐饮；均使用11月11日。'
        if key == 'home': note = '同一可见月度数值；浅色资产选12日，深色选19日，日流水均为11日。'
        if key == 'month': note = '2026年10月的月份网格；选月立即关闭，取消保留原月份，本月回到当前月。'
        if key == 'empty': note = '独立零资产空月样本；10月日历固定42格，仍保留11月11日日流水。'
        add(key, names[key], theme, ref, own, note)
add('fee', '手续费空态', 'dark', 'icost-fee-pair-empty-dark-final-safe.png', 'final-dark-fee-pair-empty.jpg', '两账户分段，空金额即显示，默认转入账户。背景账户余额不同，不能视作数值一致性证据。')
add('filled', '填满转账', 'dark', 'icost-transfer-filled-dark-final-safe.png', 'final-dark-transfer-filled.jpg', '123.45元、手续费1.23元、优惠0.45元及相同备注。背景账户余额为不同独立样本。')

def size(path):
    text = subprocess.check_output(['sips', '-g', 'pixelWidth', '-g', 'pixelHeight', str(path)], text=True)
    return tuple(int(re.search(k+r':\s*(\d+)', text).group(1)) for k in ['pixelWidth','pixelHeight'])

for pair in pairs:
    ref, own = output / pair['reference'], output / pair['candidate']
    assert ref.is_file() and own.is_file(), f'Missing safe pair: {pair["key"]}/{pair["theme"]}'
    dims = size(ref)
    assert dims == size(own), f'Native image dimensions differ: {ref.name}/{own.name}'
    prefix = f'review-{pair["theme"]}-{pair["key"]}'
    subprocess.run([str(compare), str(ref), str(own), str(output/prefix)], check=True, stdout=subprocess.DEVNULL)
    pair.update(width=dims[0], height=dims[1], difference=prefix+'-difference.png', overlay=prefix+'-overlay.png',
                reference_sha256=hashlib.sha256(ref.read_bytes()).hexdigest(), candidate_sha256=hashlib.sha256(own.read_bytes()).hexdigest())

manifest = dict(generated_at=datetime.now().astimezone().isoformat(), scope='Stage 1 core pages and shared controls; user acceptance pending',
                resizing=False, masks=[], parity_score=None, pairs=pairs)
(output/'review-manifest.json').write_text(json.dumps(manifest, ensure_ascii=False, indent=2))
template = r'''<!doctype html>
<html lang="zh-CN"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>ApolloCost 阶段一对照</title>
<style>
*{box-sizing:border-box}body{margin:0;background:#f4f5f7;color:#24272d;font:14px system-ui,-apple-system,sans-serif}header{background:white;padding:22px 28px;border-bottom:1px solid #ddd}h1{font-size:22px;margin:0 0 8px}header p{margin:0;color:#646b76;line-height:1.6}.toolbar{display:flex;align-items:center;flex-wrap:wrap;gap:10px;padding:16px 28px;background:#fff;position:sticky;top:0;z-index:2;border-bottom:1px solid #ddd}select,button{font:inherit;background:#fff;color:#30343b;border:1px solid #d5dae2;border-radius:7px;padding:7px 10px;cursor:pointer}button[aria-pressed=true]{background:#1b68dd;color:white;border-color:#1b68dd}button:disabled{opacity:.35;cursor:default}.note{padding:14px 28px;color:#5d6673;min-height:54px;line-height:1.6}.stage{padding:0 20px 24px;overflow:auto}.pair{display:grid;grid-template-columns:1fr 1fr;gap:16px;min-width:700px}.card{background:white;border:1px solid #dde1e7;border-radius:10px;overflow:auto}.label{padding:10px 12px;color:#566071;font-weight:600}.card img{display:block;max-width:100%;height:auto;margin:auto}.stack{position:relative;margin:auto;width:var(--w);max-width:100%;line-height:0}.stack img{display:block;width:100%;height:auto}.stack .own{position:absolute;left:0;top:0}.single{background:white;border:1px solid #dde1e7;border-radius:10px;overflow:auto;padding:12px}.native .card img{max-width:none}.native .pair{grid-template-columns:max-content max-content}.native .stack{max-width:none}.meta{padding:10px 28px;color:#7a828e;font-size:12px;line-height:1.6}.range{display:flex;gap:8px;align-items:center}input[type=range]{width:140px}a{color:#1766cb}.hidden{display:none!important}
</style>
<header><h1>阶段一 · 五页对照工作集</h1><p>独立虚构样本 · 原始尺寸对照 · 待集中验收。像素差异只用于定位，不能换算成完成率。</p></header>
<div class="toolbar"><select id="page" aria-label="选择页面"></select><button id="light">浅色</button><button id="dark">深色</button><select id="mode" aria-label="对照方式"><option value="pair">并排</option><option value="overlay">叠图</option><option value="difference">差异图</option></select><label><input type="checkbox" id="native">原始像素</label><label class="range hidden" id="opacityBox">复刻层 <input type="range" id="opacity" min="0" max="100" value="50"></label></div>
<div class="note" id="note"></div><main class="stage" id="stage"></main><footer class="meta" id="meta"></footer>
<script>
const data=__DATA__;let page='expense',theme='light';const q=s=>document.querySelector(s);const keys=[...new Set(data.pairs.map(p=>p.key))];for(const key of keys){const p=data.pairs.find(p=>p.key===key);const o=document.createElement('option');o.value=key;o.textContent=p.title;q('#page').append(o)}
function render(){let p=data.pairs.find(p=>p.key===page&&p.theme===theme);if(!p){p=data.pairs.find(p=>p.key===page);theme=p.theme}for(const t of ['light','dark']){q('#'+t).disabled=!data.pairs.some(p=>p.key===page&&p.theme===t);q('#'+t).setAttribute('aria-pressed',String(t===theme))}q('#note').textContent=p.note||'原版与复刻使用同尺寸截图；光标、抗锯齿和整数裁图差异均保留。';const mode=q('#mode').value;const stage=q('#stage');stage.classList.toggle('native',q('#native').checked);stage.replaceChildren();const img=(src,alt)=>{const i=new Image();i.src=src;i.alt=alt;return i};if(mode==='pair'){const row=document.createElement('div');row.className='pair';for(const [label,src] of [['iCost 原版',p.reference],['ApolloCost 复刻',p.candidate]]){const c=document.createElement('section');c.className='card';const l=document.createElement('div');l.className='label';l.textContent=label;c.append(l,img(src,label));row.append(c)}stage.append(row)}else{const c=document.createElement('div');c.className='single';const stack=document.createElement('div');stack.className='stack';stack.style.setProperty('--w',p.width+'px');stack.append(img(mode==='difference'?p.difference:p.reference,'原版或原始差异'));if(mode==='overlay'){const own=img(p.candidate,'复刻叠层');own.className='own';own.style.opacity=q('#opacity').value/100;stack.append(own)}c.append(stack);stage.append(c)}q('#opacityBox').classList.toggle('hidden',mode!=='overlay');q('#meta').textContent=p.width+' × '+p.height+' 像素 · 无缩放生成、无遮罩 · 样本和构建信息另见各图 capture.json。账本管理等后续页面属于阶段二；iCloud及安装交付属于阶段四。'}
q('#page').onchange=e=>{page=e.target.value;render()};for(const t of ['light','dark'])q('#'+t).onclick=()=>{theme=t;render()};q('#mode').onchange=render;q('#native').onchange=render;q('#opacity').oninput=()=>{const i=q('.own');if(i)i.style.opacity=q('#opacity').value/100};render();
</script></html>'''
(output/'review.html').write_text(template.replace('__DATA__', json.dumps(manifest, ensure_ascii=False).replace('</','<\/')))
print(json.dumps(dict(pairs=len(pairs), report=str(output/'review.html'), native_dimensions_verified=True, masks=[]), ensure_ascii=False))
