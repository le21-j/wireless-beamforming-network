"use strict";
const $ = id => document.getElementById(id);
let run, selected=null, loading=false;
const fmt=(x,d=1)=>Number.isFinite(x)?x.toFixed(d):"—";
const direction=r=>r.tx.toUpperCase()+" → "+r.rx.toUpperCase();
function chart(id,series,xlabel,empty,limit) {
  const el=$(id), w=Math.max(160,el.clientWidth), h=el.clientHeight;
  const left=40,right=16,top=10,bottom=23;
  const points=series.flatMap(s=>s.points).filter(p=>Number.isFinite(p[1]));
  el.replaceChildren();
  if(!points.length){const div=document.createElement("div");div.className="empty";div.textContent=empty;el.append(div);return;}
  const svg=document.createElementNS("http://www.w3.org/2000/svg","svg");
  svg.setAttribute("viewBox",`0 0 ${w} ${h}`);svg.setAttribute("role","img");svg.setAttribute("aria-label",({tx_i:"Transmit in-phase training samples",tx_q:"Transmit quadrature training samples",rx_i:"Received in-phase training samples",rx_q:"Received quadrature training samples",channel:"Relative power by subcarrier",envelope:"Received power over time",history:"UDP goodput by burst"})[id]);
  const add=(type,attrs,text)=>{const n=document.createElementNS(svg.namespaceURI,type);for(const [k,v] of Object.entries(attrs))n.setAttribute(k,v);if(text!==undefined)n.textContent=text;svg.append(n);return n;};
  let xmin=Math.min(...points.map(p=>p[0])),xmax=Math.max(...points.map(p=>p[0]));
  let ymin=Math.min(...points.map(p=>p[1])),ymax=Math.max(...points.map(p=>p[1]));
  if(id==="history")ymin=0;
  if(id==="channel")ymax=0;
  if(limit){ymin=-limit;ymax=limit;}
  if(xmax===xmin)xmax=xmin+1;
  const step=Math.max(1,Math.ceil((ymax-ymin)/4));ymin=Math.floor(ymin/step)*step;ymax=Math.max(ymin+step,Math.ceil(ymax/step)*step);
  const x=v=>left+(w-left-right)*(v-xmin)/(xmax-xmin), y=v=>h-bottom-(h-top-bottom)*(v-ymin)/(ymax-ymin);
  for(let v=ymin;v<=ymax;v+=step){add("line",{x1:left,x2:w-right,y1:y(v),y2:y(v),stroke:"#dedede"});add("text",{x:left-5,y:y(v)+3,"text-anchor":"end"},v);}
  const ticks=id==="history"&&points.length<5?[...new Set(points.map(p=>p[0]))]:[xmin,(xmin+xmax)/2,xmax];
  for(const v of ticks){add("line",{x1:x(v),x2:x(v),y1:top,y2:h-bottom,stroke:"#dedede"});add("text",{x:x(v),y:h-5,"text-anchor":"middle"},xlabel(v));}
  add("rect",{x:left,y:top,width:w-left-right,height:h-top-bottom,fill:"none",stroke:"#aaa"});
  for(const s of series) {
    if(!s.points.length)continue;
    add("polyline",{points:s.points.map(p=>x(p[0])+","+y(p[1])).join(" "),stroke:s.color,fill:"none","stroke-width":1.4,"stroke-linejoin":"round"});
    if(id==="history")for(const p of s.points){let c=add("circle",{cx:x(p[0]),cy:y(p[1]),r:p[0]===selected?5:3.4,fill:s.color});c.addEventListener("click",()=>{selected=p[0];render();});}
  }
  el.append(svg);
}
function render() {
  const all=(run?.frames??[]).map((r,i)=>({...r,idx:i+1})), rows=all.filter(r=>!$("direction").value||r.tx===$("direction").value);
  const r=rows.find(r=>r.idx===selected)??rows.at(-1);
  $("burst").textContent=r?`Burst #${r.idx} · Pluto ${direction(r)}`:"Awaiting results";
  $("good").textContent=fmt(r?.kbps,2);$("delivered").textContent=r?r.verified+" / "+r.count:"—";
  $("snr").textContent=fmt(r?.esno_db);$("cfo").textContent=fmt(r?.cfo_hz==null?null:r.cfo_hz/1000,2);
  $("gain").textContent=run?run.gain_db+" dB":"—";
  $("follow").textContent=selected===null?"Following latest":"Follow latest";
  for(const id of ["s2","s8"])$(id).textContent=run?.boards[id]??"Awaiting board check";
  const filtered=key=>rows.filter(r=>r.tx===key).map(r=>[r.idx,r.kbps]);
  chart("history",[{points:filtered("s2"),color:"#252525"},{points:filtered("s8"),color:"#1449cc"}],v=>"#"+Math.round(v),"Awaiting verified bursts");
  const env=r?.envelope??[], ch=r?.channel??[];
  for (const side of ["tx", "rx"]) {
    const traces = ["i", "q"].map(part => r?.[side + "_" + part] ?? []);
    // Use one vertical scale per radio so I and Q amplitudes are comparable.
    const limit = Math.max(1, ...traces.flat().map(Math.abs));
    for (const [index, part] of ["i", "q"].entries()) {
      chart(side + "_" + part, [{
        points: traces[index].map((value, sample) => [sample, value]),
        color: side === "tx" ? "#202020" : "#1449cc"
      }], Math.round, "No training samples recorded", limit);
    }
  }
  chart("envelope", [{points:env.map((v,i)=>[(i+.5)*r.capture_samples/env.length/5000,v]),color:"#1449cc"}],
    v=>v.toFixed(1),"No capture power recorded");
  chart("channel",[ch.slice(0,26),ch.slice(26)].map((half,i)=>({points:half.map((v,j)=>[j+(i?1:-26),v]),color:"#1449cc"})),v=>Math.round(v),"No training measurement for this burst");
  const log=$("log");log.replaceChildren();
  for(const row of [...rows].reverse()) {
    const tr=document.createElement("tr");tr.tabIndex=0;if(row.idx===r?.idx)tr.className="selected";
    const select=()=>{selected=row.idx;render();};tr.onclick=select;tr.onkeydown=e=>{if(e.key==="Enter")select();};
    for(const [i,t] of ["#"+row.idx,direction(row),row.stride+" samples",row.verified+" / "+row.count,row.duplicate,fmt(row.kbps,2)+" kbit/s",fmt(row.tx_ms)+" ms",fmt(row.rx_ms)+" ms"].entries()){
      const cell=tr.insertCell();cell.textContent=t;if(i===3&&row.verified<row.count)cell.className="warn";
    }
    log.append(tr);
  }
  $("detail").textContent=r?`Burst #${r.idx} · ${r.valid_slots} CRC-valid frames · ${r.duplicate} duplicate deliveries · ${r.skipped??0} repeat slots skipped · ${r.mismatches} payload mismatches · ${fmt(r.seconds,2)} s elapsed`:"Awaiting burst results.";
  const stale=run?.state==="running" && Date.now()-Date.parse(run.updated)>90000;
  $("status").textContent=stale?"Telemetry stale":({running:"Live sweep",complete:"Recorded session",error:"Run stopped"}[run?.state]??"Ready");
  $("status").dataset.mode=stale?"error":run?.state;
  $("phase").textContent=run?.error?.split("\n")[0]??run?.phase??"Waiting for a local session";
}
async function refresh() {
  if(loading)return;loading=true;
  try {
    const select=$("session"),want=select.value;
    const resp=await fetch("/api/state?session="+encodeURIComponent(want),{cache:"no-store"});
    if(!resp.ok)throw Error("Monitor unavailable");
    const result=await resp.json();
    if(want!==select.value)return;
    if(run?.id!==result.run?.id)selected=null;
    const changed=run?.id!==result.run?.id||run?.updated!==result.run?.updated;
    run=result.run;
    if(select.dataset.ids!==result.sessions.join(",")){
      select.replaceChildren(new Option("Latest run",""),...result.sessions.map(id=>new Option(id,id)));
      select.value=want;select.dataset.ids=result.sessions.join(",");
    }
    if(changed||!run||$("status").dataset.mode==="error"||
       (run.state==="running"&&Date.now()-Date.parse(run.updated)>90000))render();
  } catch(e){$("status").textContent="Session unavailable";$("status").dataset.mode="error";$("phase").textContent=String(e.message);}
  finally{loading=false;}
}
$("session").onchange=()=>{selected=null;refresh();};
$("direction").onchange=()=>{selected=null;render();};$("follow").onclick=()=>{selected=null;render();};
new ResizeObserver(()=>{if(run)render();}).observe($("history"));
refresh();setInterval(refresh,1500);
