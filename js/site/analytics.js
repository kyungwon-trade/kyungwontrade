/* 경원상사 홈페이지 방문 통계 수집 (익명)
 * · 방문자 IP 원문은 저장하지 않습니다. 브라우저가 만든 익명 세션 ID만 씁니다.
 * · 페이지뷰 1건 + 원페이지 섹션 체류(2초 이상·세션당 1회) + 상단 서브바 메뉴 클릭.
 * · 국가 코드는 공개 IP 조회 서비스에서 2자리 코드만 받아 저장하고 IP는 버립니다.
 * · 어떤 실패에도 홈페이지 표시·속도에 영향을 주지 않습니다.
 */
(() => {
  try {
    const cfg = window.KW_SUPABASE || {};
    if (!cfg.url || !cfg.anonKey || !window.fetch) return;
    if (!/^https?:$/.test(location.protocol)) return;

    const ua = navigator.userAgent || '';
    if (navigator.webdriver) return; // 자동화 브라우저 제외
    if (/(bot|crawl|spider|slurp|yeti|daum|naver|google|bing|duckduckgo|baidu|yandex|facebookexternalhit|kakaotalk|telegrambot|whatsapp|twitterbot|linkedinbot|slackbot|discordbot|preview|lighthouse|pagespeed|gtmetrix|pingdom|uptime|monitor|headlesschrome|phantomjs|puppeteer|playwright|python-requests|curl\/|wget|go-http-client|axios)/i.test(ua)) return;
    const navEntry = (performance.getEntriesByType && performance.getEntriesByType('navigation')[0]) || null;
    if (navEntry && navEntry.type === 'prerender') return;

    const API = cfg.url.replace(/\/+$/, '') + '/rest/v1/rpc/';
    const headers = { 'Content-Type': 'application/json', apikey: cfg.anonKey, Authorization: 'Bearer ' + cfg.anonKey };
    const rpc = (fn, body) => fetch(API + fn, { method: 'POST', keepalive: true, headers, body: JSON.stringify(body) }).catch(() => {});

    // ----- 익명 세션 ID (탭/세션 단위) -----
    const store = {
      get(k) { try { return sessionStorage.getItem(k); } catch (e) { return null; } },
      set(k, v) { try { sessionStorage.setItem(k, v); } catch (e) {} }
    };
    let sid = store.get('kw_vsid') || '';
    if (!/^[A-Za-z0-9_-]{8,64}$/.test(sid)) {
      sid = (window.crypto && crypto.randomUUID)
        ? crypto.randomUUID()
        : (Date.now().toString(36) + '-' + Math.random().toString(36).slice(2, 12));
      store.set('kw_vsid', sid);
    }
    const lang = (document.documentElement.lang || '').toLowerCase().startsWith('en') ? 'en' : 'ko';

    // ----- 1) 페이지뷰 -----
    const cleanPath = (p) => {
      let x = String(p || '/').replace(/\/index\.html?$/i, '/');
      x = x.replace(/^\/kyungwontrade(?=\/|$)/i, '') || '/';
      if (x.charAt(0) !== '/') x = '/' + x;
      return x.slice(0, 200);
    };
    const path = cleanPath(location.pathname);
    const device = ((window.matchMedia && matchMedia('(pointer: coarse)').matches) || /Mobi|Android|iPhone|iPad|iPod/i.test(ua)) ? 'mobile' : 'desktop';

    let referrer = '';
    try {
      if (document.referrer) {
        const h = new URL(document.referrer).hostname.replace(/^www\./i, '').toLowerCase();
        const me = location.hostname.replace(/^www\./i, '').toLowerCase();
        if (h && h !== me) referrer = h.slice(0, 200);
      }
    } catch (e) {}

    const lookupCountry = () => new Promise((resolve) => {
      const ask = (url, pick, done) => {
        const ctl = typeof AbortController !== 'undefined' ? new AbortController() : null;
        const timer = setTimeout(() => { try { ctl && ctl.abort(); } catch (e) {} done(''); }, 2500);
        fetch(url, { signal: ctl ? ctl.signal : undefined, cache: 'no-store', credentials: 'omit', referrerPolicy: 'no-referrer' })
          .then(r => r.ok ? r.json() : null)
          .then(d => { clearTimeout(timer); done(pick(d)); })
          .catch(() => { clearTimeout(timer); done(''); });
      };
      ask('https://api.country.is/', d => d && typeof d.country === 'string' ? d.country : '', (c1) => {
        if (/^[A-Za-z]{2}$/.test(c1)) return resolve(c1.toUpperCase());
        ask('https://ipwho.is/?fields=country_code', d => d && d.success !== false && typeof d.country_code === 'string' ? d.country_code : '', (c2) => {
          resolve(/^[A-Za-z]{2}$/.test(c2) ? c2.toUpperCase() : 'UNKNOWN');
        });
      });
    });

    const sendPageView = () => {
      lookupCountry().then((country) => rpc('record_page_view', {
        p_path: path, p_lang: lang, p_country: country, p_device: device, p_referrer: referrer, p_session_id: sid
      }));
    };

    // ----- 2) 원페이지 섹션 관심도: 2초 이상 체류=view, 서브바 클릭=click -----
    const SECTIONS = ['overview', 'ceo', 'vision', 'history', 'cert', 'biz-make', 'biz-sales', 'biz-qc', 'biz-csr', 'biz-buyer', 'rnd', 'factory', 'press', 'location'];
    const seenView = new Set();
    const seenClick = new Set();
    SECTIONS.forEach((id) => {
      if (store.get('kw_sv_' + id)) seenView.add(id);
      if (store.get('kw_sc_' + id)) seenClick.add(id);
    });
    const sendSection = (section, type) => rpc('record_section_event', {
      p_section: section, p_lang: lang, p_event_type: type, p_session_id: sid
    });

    const trackSections = () => {
      if (typeof IntersectionObserver !== 'function') return;
      const timers = new Map();
      const io = new IntersectionObserver((entries) => {
        entries.forEach((en) => {
          const id = en.target.id;
          if (en.isIntersecting) {
            if (seenView.has(id) || timers.has(id)) return;
            timers.set(id, setTimeout(() => {
              timers.delete(id);
              if (seenView.has(id)) return;
              seenView.add(id);
              store.set('kw_sv_' + id, '1');
              sendSection(id, 'view');
            }, 2000));
          } else if (timers.has(id)) {
            clearTimeout(timers.get(id));
            timers.delete(id);
          }
        });
      }, { threshold: 0, rootMargin: '0px 0px -12% 0px' });
      SECTIONS.forEach((id) => { const el = document.getElementById(id); if (el) io.observe(el); });
    };

    const trackClicks = () => {
      document.addEventListener('click', (e) => {
        const a = e.target && e.target.closest ? e.target.closest('#subnav a[href^="#"]') : null;
        if (!a) return;
        const id = (a.getAttribute('href') || '').slice(1).toLowerCase();
        if (!SECTIONS.includes(id) || seenClick.has(id)) return;
        seenClick.add(id);
        store.set('kw_sc_' + id, '1');
        sendSection(id, 'click');
      }, true);
    };

    const start = () => { sendPageView(); trackSections(); trackClicks(); };
    const idle = (fn) => (window.requestIdleCallback ? requestIdleCallback(fn, { timeout: 4000 }) : setTimeout(fn, 1200));
    if (document.readyState === 'complete') idle(start);
    else window.addEventListener('load', () => idle(start), { once: true });
  } catch (e) { /* 통계는 조용히 실패 */ }
})();
