/* 단어 리빌, 스크롤 진행바·고정 서브바 스크롤스파이, 부드러운 스크롤(Lenis), 앵커 이동 */
(()=>{
const {reduce,css,hasGsap,$}=KW;
const hdr=$('#hdr'),menu=$('#menu'),subnav=$('.subnav'),subUl=$('#subnav'),root=document.documentElement;
/* 단어 리빌 */
const rv=$('#reveal');rv.innerHTML=rv.textContent.trim().split(/\s+/).map(w=>`<span class="w">${w}</span>`).join(' ');
const words=[...rv.querySelectorAll('.w')];

/* 고정 헤더(68px)+서브바 높이를 재서 앵커 오프셋을 맞춘다 — 탭 클릭 시 제목이 바 밑에 가리지 않게 */
let anchor=138;
function measureAnchor(){const inset=parseFloat(getComputedStyle(root).paddingTop)||0;
 anchor=Math.round(inset+hdr.offsetHeight+(subnav?subnav.offsetHeight:0)+12);
 root.style.setProperty('--kw-anchor',anchor+'px');}
measureAnchor();addEventListener('resize',measureAnchor);

/* 서브바 스크롤스파이: 페이지 실제 순서대로 [기준 요소 id, 서브바 링크]. 서브바는 COMPANY~찾아오시는 길 전 구간 고정이고 현재 구간만 따라 하이라이트한다 */
const subLinks=[...document.querySelectorAll('#subnav a')];
const spy=[['overview','#overview'],['ceo','#ceo'],['vision','#vision'],['history','#history'],['cert','#cert'],
 ['business','#biz-make'],['biz-make','#biz-make'],['biz-sales','#biz-sales'],['biz-qc','#biz-qc'],['biz-csr','#biz-csr'],['biz-buyer','#biz-buyer'],
 ['rnd','#rnd'],['factory','#factory'],['factory-ov','#factory'],['press','#press'],['location','#location']]
 .map(([id,href])=>({el:document.getElementById(id),href})).filter(a=>a.el);
const mainMap={overview:'company',ceo:'company',vision:'company',history:'company',cert:'company','biz-make':'business','biz-sales':'business','biz-qc':'business','biz-csr':'business','biz-buyer':'business',rnd:'rnd',factory:'factory',press:'press'};
let active=null;
function showActiveLink(href){
 if(!href||!subUl)return;const a=subLinks.find(x=>x.getAttribute('href')===href);if(!a)return;
 const r=a.getBoundingClientRect(),u=subUl.getBoundingClientRect();
 if(r.left<u.left+8||r.right>u.right-8){const left=subUl.scrollLeft+(r.left+r.right)/2-(u.left+u.right)/2;subUl.scrollTo({left,behavior:reduce?'auto':'smooth'})}
}
function setActive(href){
 if(href===active)return;active=href;
 subLinks.forEach(a=>{const on=a.getAttribute('href')===href;a.classList.toggle('on',on);if(on)a.setAttribute('aria-current','true');else a.removeAttribute('aria-current')});
 const onMain=href?mainMap[href.slice(1)]||null:null;
 menu.querySelectorAll('a[data-sec]').forEach(a=>a.classList.toggle('on',a.dataset.sec===onMain));
 showActiveLink(href);
}

/* 스크롤 상태 */
const prog=$('#progress');
function onScroll(){const y=scrollY;hdr.classList.toggle('scrolled',y>10);
 prog.style.transform=`scaleX(${y/Math.max(1,document.documentElement.scrollHeight-innerHeight)})`;
 {const r=rv.getBoundingClientRect();const p=Math.min(1,Math.max(0,(innerHeight*.85-r.top)/(r.height+innerHeight*.3)));words.forEach((w,i)=>w.classList.toggle('lit',reduce||i/words.length<p))}
 let cur=null;const line=anchor+14;
 for(const s of spy){if(s.el.getBoundingClientRect().top<=line)cur=s.href;else break}
 if(innerHeight+y>=root.scrollHeight-4)cur='#location';
 setActive(cur);
}
addEventListener('scroll',onScroll,{passive:true});onScroll();
/* 폰트·이미지 로드 뒤 높이와 활성 탭 위치를 한 번 더 맞춘다 */
const remeasure=()=>{measureAnchor();onScroll();showActiveLink(active)};
addEventListener('load',remeasure);
if(document.fonts&&document.fonts.ready)document.fonts.ready.then(remeasure).catch(()=>{});

let lenis=null;
if(!reduce&&typeof Lenis!=='undefined'){lenis=new Lenis({lerp:.1,smoothWheel:true});
 if(hasGsap){lenis.on('scroll',ScrollTrigger.update);gsap.ticker.add(t=>lenis.raf(t*1000));gsap.ticker.lagSmoothing(0)}else{(function r(t){lenis.raf(t);requestAnimationFrame(r)})(0)}}
document.querySelectorAll('a[href^="#"]').forEach(a=>a.addEventListener('click',e=>{const id=a.getAttribute('href');if(KW_TEXT.blockEnglishAnchor&&id==='#english')return e.preventDefault();
 const el=id==='#top'?document.body:document.querySelector(id==='#company'?'#overview':id);if(!el)return;e.preventDefault();
 if(id==='#top'){try{history.replaceState(null,'',location.pathname+location.search)}catch(_){}}
 if(lenis)lenis.scrollTo(el,{offset:id==='#top'?0:-anchor,duration:1.4});else el.scrollIntoView({behavior:reduce?'auto':'smooth'});}));
})();
