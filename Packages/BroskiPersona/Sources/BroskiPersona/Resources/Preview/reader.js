(async () => {
  const [mode,text,lang,run] = JSON.parse(new TextDecoder().decode(Uint8Array.from(atob(payload),c=>c.charCodeAt(0))));
  const root=document.querySelector('main');
  function el(tag,value,parent=root,cls=''){
    const n=document.createElement(tag); n.className=cls;
    if(value!=null)n.textContent=value;
    parent.append(n); return n;
  }
  const tools=()=>el('div',null,root,'tools');
  function button(p,label,fn){const b=el('button',label,p);b.onclick=fn;return b}
  function highlight(s,l){
    if(s.length>200000)return null;
    const aliases={py:'python',rs:'rust',rb:'ruby',kt:'kotlin',md:'markdown',jsx:'javascript',tsx:'typescript',zsh:'bash',sh:'bash',yml:'yaml',toml:'ini',mm:'objectivec',m:'objectivec',plist:'xml',svg:'xml'};
    l=aliases[l]||l;
    if(hljs.getLanguage(l))return hljs.highlight(s,{language:l,ignoreIllegals:true}).value;
    if(s.length<35000)return hljs.highlightAuto(s,['javascript','python','swift','json','xml','css','sql','bash','cpp','go','rust']).value;
    return null;
  }
  async function diagram(s,parent){
    if(s.length>50000)throw Error('图表超过 50,000 字符');
    mermaid.initialize({startOnLoad:false,securityLevel:'strict',theme:matchMedia('(prefers-color-scheme: dark)').matches?'dark':'neutral',suppressErrorRendering:true});
    const {svg}=await mermaid.render('chart'+Math.random().toString(36).slice(2),s);
    const img=el('img',null,parent);img.src='data:image/svg+xml;charset=utf-8,'+encodeURIComponent(svg);
  }
  function table(rows){
    if(!rows.length)throw Error('表格为空');
    const [head,...data]=rows;
    const bar=tools(),filter=el('input',null,bar);filter.placeholder='筛选行';
    const info=el('span','',bar,'muted'),select=el('select',null,bar);
    el('option','仅表格',select).value='';
    head.forEach((h,i)=>{if(data.some(r=>String(r[i]??'').trim()&&Number.isFinite(Number(r[i]))))el('option','柱状图 · '+(h||i+1),select).value=i});
    const chart=el('section'),wrap=el('div',null,root,'scroll'),t=el('table',null,wrap);
    const tr=el('tr',null,el('thead',null,t)),body=el('tbody',null,t);
    let sort=-1,dir=1,start=0;
    head.forEach((h,i)=>button(el('th',null,tr),h||'列 '+(i+1),()=>{dir=sort===i?-dir:1;sort=i;start=0;draw()}));
    const pages=tools(),prev=button(pages,'上一页',()=>{start-=100;draw()}),next=button(pages,'下一页',()=>{start+=100;draw()});
    function draw(){
      const q=filter.value.toLowerCase(),list=data.filter(r=>!q||r.some(v=>String(v).toLowerCase().includes(q)));
      if(sort>=0)list.sort((a,b)=>dir*String(a[sort]??'').localeCompare(String(b[sort]??''),'zh',{numeric:true}));
      body.replaceChildren();chart.replaceChildren();prev.disabled=start===0;next.disabled=start+100>=list.length;
      info.textContent=list.length+' 行 · '+head.length+' 列 · 第 '+(start/100+1)+' 页';
      for(const row of list.slice(start,start+100)){const tr=el('tr',null,body);head.forEach((_,i)=>el('td',row[i]??'',tr))}
      if(select.value!==''){
        const i=+select.value,points=list.slice(start,start+20).filter(r=>String(r[i]??'').trim()&&Number.isFinite(+r[i]));
        const max=Math.max(1,...points.map(r=>Math.abs(+r[i])));
        el('div','当前页前 20 行 · '+head[i],chart,'muted');
        for(const row of points){const line=el('div',null,chart,'bar');el('span',row[0],line);const mark=el('i',null,line);mark.style.width=Math.abs(+row[i])/max*100+'%';if(+row[i]<0)mark.style.background='#cf684c';el('b',row[i],line)}
      }
    }
    filter.oninput=()=>{start=0;draw()};select.onchange=draw;draw();
  }
  function tree(parent,key,value,depth=0){
    if(!value||typeof value!=='object'){el('div',key+'  '+JSON.stringify(value),parent,'leaf mono');return}
    const entries=Object.entries(value),d=el('details',null,parent),label=Array.isArray(value)?'数组':'对象';
    el('summary',key+' · '+label+' ('+entries.length+')',d);
    let offset=0;
    function more(){for(const [k,v] of entries.slice(offset,offset+100))tree(d,k,v,depth+1);offset+=100;if(offset<entries.length)button(d,'继续展开',e=>{e.target.remove();more()})}
    d.ontoggle=()=>{if(d.open&&!offset)more()};d.open=depth===0;
  }
  try{
    if(mode==='html'){
      root.className='frame';
      const f=el('iframe');f.setAttribute('sandbox',run?'allow-scripts':'');f.title='HTML 预览';f.srcdoc=text;
    }else if(mode==='svg'){
      const img=el('img',null,root,'vector');img.onerror=()=>el('p','无法解析 SVG，请检查源码。');img.src='data:image/svg+xml;charset=utf-8,'+encodeURIComponent(text);
    }else if(mode==='code'){
      root.className='wide';const bar=tools();el('span',(lang||'自动识别')+' · '+text.split('\n').length+' 行',bar,'muted');
      const pre=el('pre');button(bar,'自动换行',()=>pre.classList.toggle('wrap'));
      const code=el('code',null,pre);const html=highlight(text,lang.toLowerCase());
      if(html)code.innerHTML=html;else code.textContent=text;
      if(text.length<200000){
        const lines=document.createDocumentFragment();let line=el('span',null,lines),stack=[];
        function visit(n){
          if(n.nodeType===3){n.data.split('\n').forEach((s,i)=>{if(i)line=el('span',null,lines);if(s)el('span',s,line,stack.join(' '))})}
          else{stack.push(n.className);n.childNodes.forEach(visit);stack.pop()}
        }
        code.childNodes.forEach(visit);code.replaceChildren(lines);code.className='numbered';
      }
    }else if(mode==='md'){
      const md=markdownit({html:false,linkify:true,breaks:false});
      root.innerHTML=DOMPurify.sanitize(md.render(text),{USE_PROFILES:{html:true}});
      root.querySelectorAll('table').forEach(t=>{const w=document.createElement('div');w.className='scroll';t.replaceWith(w);w.append(t)});
      for(const c of root.querySelectorAll('pre code')){
        const l=c.className.replace('language-','');
        if(l==='mermaid'&&window.mermaid){const p=el('div',null,c.parentNode.parentNode,'diagram');c.parentNode.replaceWith(p);try{await diagram(c.textContent,p)}catch(e){p.textContent=e.message}}
        else{const h=highlight(c.textContent,l);if(h)c.innerHTML=h}
      }
      if(window.renderMathInElement)renderMathInElement(root,{throwOnError:false,trust:false,delimiters:[{left:'$$',right:'$$',display:true},{left:'$',right:'$',display:false},{left:'\\(',right:'\\)',display:false},{left:'\\[',right:'\\]',display:true}]});
    }else if(mode==='math'){
      katex.render(text.trim().replace(/^\$\$|\$\$$/g,''),root,{displayMode:true,throwOnError:false,trust:false,maxExpand:500});
    }else if(mode==='diagram'){await diagram(text,root)}
    else if(mode==='table'){
      const parsed=Papa.parse(text,{delimiter:lang==='tsv'?'\t':lang==='psv'?'|':'',skipEmptyLines:'greedy',preview:10002});
      if(parsed.data.length>10001)el('p','仅展示前 10,000 行');
      if(parsed.data.some(r=>r.length>200))throw Error('超过 200 列，请查看源码');
      table(parsed.data.slice(0,10001));
    }else if(mode==='json'){
      const data=['jsonl','ndjson'].includes(lang)?text.split(/\r?\n/).filter(s=>s.trim()).map(s=>JSON.parse(s)):JSON.parse(text);
      if(lang==='ipynb'&&Array.isArray(data.cells)){
        el('h2','Notebook');el('p','只读单元格 · 不执行代码',root,'muted');
        for(const cell of data.cells.slice(0,300)){el('small',cell.cell_type);el('pre',[cell.source].flat().join(''),root,'wrap')}
      }else tree(root,'JSON',data);
    }else if(mode==='records'){
      const names={FN:'姓名',ORG:'组织',TEL:'电话',EMAIL:'邮箱',ADR:'地址',SUMMARY:'日程',DTSTART:'开始',DTEND:'结束',LOCATION:'地点',DESCRIPTION:'说明',URL:'链接',RRULE:'重复',NOTE:'备注'};
      for(const line of text.replace(/\r?\n[ \t]/g,'').split(/\r?\n/)){
        const i=line.indexOf(':'),key=line.slice(0,i).split(';')[0].split('.').pop().toUpperCase();
        if(Object.hasOwn(names,key))el(['FN','SUMMARY'].includes(key)?'h2':'div',names[key]+'  '+line.slice(i+1).replace(/\\n/g,'\n').replace(/\\,/g,','),root,'plain');
      }
      if(!root.childElementCount)throw Error('未找到日程或联系人字段');
    }else el('div',text,root,'plain');
  }catch(e){el('p','预览失败 · '+e.message,root,'error');el('pre',text.slice(0,50000),root,'wrap')}
})();
