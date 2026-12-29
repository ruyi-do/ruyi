(() => {
  const root = document.documentElement;
  const themeBtn = document.getElementById('theme-toggle');
  const themeIconSun = themeBtn?.querySelector('.icon-sun');
  const themeIconMoon = themeBtn?.querySelector('.icon-moon');

  const themeMeta = document.getElementById('theme-color-meta');
  const reduceMotionQuery = window.matchMedia('(prefers-reduced-motion: reduce)');
  const prefersReducedMotion = () => reduceMotionQuery.matches;

  function syncThemeButton() {
    const isDark = root.dataset.theme === 'dark';
    if (themeIconSun) themeIconSun.style.display = isDark ? 'block' : 'none';
    if (themeIconMoon) themeIconMoon.style.display = isDark ? 'none' : 'block';
    if (themeMeta) themeMeta.setAttribute('content', isDark ? '#141318' : '#f4efe4');
    themeBtn?.setAttribute('aria-label', isDark ? '切换为浅色模式' : '切换为深色模式');
    themeBtn?.setAttribute('title', isDark ? '切换为浅色模式' : '切换为深色模式');
  }

  syncThemeButton();

  let themeFadeTimer = 0;

  function applyTheme(next) {
    root.dataset.theme = next;
    try {
      localStorage.setItem('ruyi-guide-theme', next);
    } catch {
      // Storage may be unavailable in private browsing contexts.
    }
    syncThemeButton();
  }

  themeBtn?.addEventListener('click', () => {
    const next = root.dataset.theme === 'dark' ? 'light' : 'dark';
    if (prefersReducedMotion()) {
      applyTheme(next);
      return;
    }
    if (typeof document.startViewTransition === 'function') {
      const rect = themeBtn.getBoundingClientRect();
      const x = rect.left + rect.width / 2;
      const y = rect.top + rect.height / 2;
      const radius = Math.hypot(
        Math.max(x, window.innerWidth - x),
        Math.max(y, window.innerHeight - y)
      );
      root.style.setProperty('--theme-origin-x', `${x.toFixed(1)}px`);
      root.style.setProperty('--theme-origin-y', `${y.toFixed(1)}px`);
      root.style.setProperty('--theme-origin-r', `${Math.ceil(radius)}px`);
      const transition = document.startViewTransition(() => applyTheme(next));
      transition?.ready?.catch(() => {});
    } else {
      root.classList.add('theme-fade');
      window.clearTimeout(themeFadeTimer);
      themeFadeTimer = window.setTimeout(() => root.classList.remove('theme-fade'), 420);
      applyTheme(next);
    }
  });

  async function copyText(text) {
    let ok = false;
    try {
      if (navigator.clipboard && window.isSecureContext) {
        await navigator.clipboard.writeText(text);
        ok = true;
      }
    } catch {
      ok = false;
    }
    if (!ok) {
      const ta = document.createElement('textarea');
      ta.value = text;
      ta.style.position = 'fixed';
      ta.style.opacity = '0';
      document.body.appendChild(ta);
      ta.select();
      try {
        ok = document.execCommand('copy');
      } catch {
        ok = false;
      }
      ta.remove();
    }
    return ok;
  }

  // Lightweight syntax highlighting; rebuilds only text nodes so copy text stays identical.
  const SH_RE = /(#[^\n]*)|("(?:\\.|[^"\\])*"|'[^']*')|(--[a-zA-Z][\w-]*)|(\b(?:export|cd|cp|ls|tar|shasum|mkdir|curl|sudo|apt-get|dnf|corepack|pnpm|go|npm|python3)\b)|(\b\d+\b)/g;
  const TS_RE = /(\/\/[^\n]*)|("(?:\\.|[^"\\])*"|'[^']*')|(\b(?:import|from|const|let|await|async|new|function|return)\b)|(\b\d+\b)/g;

  function highlightCode(codeEl, mode) {
    const text = codeEl.textContent || '';
    const re = mode === 'ts' ? TS_RE : SH_RE;
    re.lastIndex = 0;
    const frag = document.createDocumentFragment();
    let last = 0;
    let m;
    while ((m = re.exec(text)) !== null) {
      if (m.index > last) frag.appendChild(document.createTextNode(text.slice(last, m.index)));
      const span = document.createElement('span');
      span.className = m[1] ? 'tok-c' : m[2] ? 'tok-s' : m[3] ? 'tok-f' : m[4] ? 'tok-k' : 'tok-n';
      span.textContent = m[0];
      frag.appendChild(span);
      last = re.lastIndex;
    }
    if (last < text.length) frag.appendChild(document.createTextNode(text.slice(last)));
    codeEl.textContent = '';
    codeEl.appendChild(frag);
  }

  document.querySelectorAll('.code-block').forEach((block) => {
    const pre = block.querySelector('pre');
    if (!pre) return;
    const codeEl = pre.querySelector('code');
    if (codeEl) {
      const mode = (block.querySelector('.code-title')?.textContent || '').includes('TypeScript') ? 'ts' : 'sh';
      highlightCode(codeEl, mode);
    }

    const btn = document.createElement('button');
    btn.type = 'button';
    btn.className = 'copy-btn';
    btn.innerHTML = '<span>复制</span>';
    btn.setAttribute('aria-label', '复制代码块内容');
    btn.addEventListener('click', async () => {
      const text = pre.innerText;
      const ok = await copyText(text);
      btn.querySelector('span').textContent = ok ? '已复制' : '复制失败';
      btn.classList.toggle('copied', ok);
      window.setTimeout(() => {
        btn.querySelector('span').textContent = '复制';
        btn.classList.remove('copied');
      }, 1800);
    });
    block.appendChild(btn);
  });

  const heroCopy = document.getElementById('hero-copy');
  const heroBody = document.querySelector('.hero-terminal .terminal-body');
  heroCopy?.addEventListener('click', async () => {
    if (!heroBody) return;
    const raw = heroBody.innerText.replace(/^\$ /gm, '');
    const ok = await copyText(raw);
    const label = heroCopy.querySelector('span');
    if (label) label.textContent = ok ? '已复制' : '复制失败';
    heroCopy.classList.toggle('copied', ok);
    window.setTimeout(() => {
      if (label) label.textContent = '复制';
      heroCopy.classList.remove('copied');
    }, 1800);
  });

  // Hover anchor links on section headings for deep linking.
  document.querySelectorAll('.doc-section').forEach((sec) => {
    const h2 = sec.querySelector('h2');
    if (h2 && !h2.querySelector('.heading-anchor')) {
      const a = document.createElement('a');
      a.className = 'heading-anchor';
      a.href = `#${sec.id}`;
      a.setAttribute('aria-label', `链接到 ${h2.textContent}`);
      a.textContent = '#';
      h2.appendChild(a);
    }
  });
  document.querySelectorAll('.doc-section h3[id]').forEach((h3) => {
    if (h3.querySelector('.heading-anchor')) return;
    const a = document.createElement('a');
    a.className = 'heading-anchor';
    a.href = `#${h3.id}`;
    a.setAttribute('aria-label', `链接到 ${h3.textContent}`);
    a.textContent = '#';
    h3.appendChild(a);
  });

  const sidebarLinks = Array.from(document.querySelectorAll('.sidebar nav a[href^="#"]'));
  const sections = sidebarLinks
    .map((link) => document.getElementById(decodeURIComponent(link.getAttribute('href').slice(1))))
    .filter(Boolean);

  const sidebarNavEl = document.querySelector('.sidebar nav');
  let liquidLayer = null;
  let liquidBlob = null;
  let liquidGhost = null;
  let liquidBar = null;
  let liquidRect = null;
  let ghostTimer = 0;
  let gooTimer = 0;
  let activeLinkId = null;

  function ensureLiquid() {
    if (!sidebarNavEl || liquidBlob) return;
    liquidLayer = document.createElement('span');
    liquidLayer.className = 'sidebar-liquid';
    liquidLayer.setAttribute('aria-hidden', 'true');
    liquidGhost = document.createElement('span');
    liquidGhost.className = 'liquid-ghost';
    liquidBlob = document.createElement('span');
    liquidBlob.className = 'liquid-blob';
    liquidLayer.append(liquidGhost, liquidBlob);
    liquidBar = document.createElement('span');
    liquidBar.className = 'sidebar-liquid-bar';
    liquidBar.setAttribute('aria-hidden', 'true');
    sidebarNavEl.prepend(liquidLayer);
    sidebarNavEl.prepend(liquidBar);
  }

  function rectInNav(link) {
    const navRect = sidebarNavEl.getBoundingClientRect();
    const r = link.getBoundingClientRect();
    return {
      x: r.left - navRect.left + sidebarNavEl.scrollLeft,
      y: r.top - navRect.top + sidebarNavEl.scrollTop,
      w: r.width,
      h: r.height,
    };
  }

  function moveLiquid(link, animate = true) {
    if (!sidebarNavEl || !link) return;
    ensureLiquid();
    const next = rectInNav(link);
    if (!next.w || !next.h) return;
    const prev = liquidRect;
    const moving = prev && (Math.abs(prev.y - next.y) > 1 || Math.abs(prev.h - next.h) > 1);
    if (animate && moving && !prefersReducedMotion()) {
      if (liquidLayer) {
        liquidLayer.classList.add('moving');
        window.clearTimeout(gooTimer);
        gooTimer = window.setTimeout(() => liquidLayer.classList.remove('moving'), 700);
      }
      if (liquidGhost) {
        liquidGhost.style.width = `${prev.w}px`;
        liquidGhost.style.height = `${prev.h}px`;
        liquidGhost.style.transform = `translate3d(${prev.x}px, ${prev.y}px, 0)`;
        liquidGhost.classList.remove('fade');
        void liquidGhost.offsetWidth;
        liquidGhost.classList.add('fade');
        window.clearTimeout(ghostTimer);
        ghostTimer = window.setTimeout(() => liquidGhost.classList.remove('fade'), 560);
      }
    } else if (!animate && liquidLayer) {
      liquidLayer.classList.remove('moving');
      liquidGhost?.classList.remove('fade');
    }
    if (!animate) {
      liquidBlob.classList.add('no-anim');
      liquidBar.classList.add('no-anim');
    }
    liquidBlob.style.width = `${next.w}px`;
    liquidBlob.style.height = `${next.h}px`;
    liquidBlob.style.transform = `translate3d(${next.x}px, ${next.y}px, 0)`;
    liquidBar.style.height = `${Math.max(12, next.h - 16)}px`;
    liquidBar.style.transform = `translate3d(${next.x}px, ${next.y + 8}px, 0)`;
    liquidBar.style.opacity = '1';
    if (!animate) {
      window.requestAnimationFrame(() => {
        liquidBlob.classList.remove('no-anim');
        liquidBar.classList.remove('no-anim');
      });
    }
    liquidRect = next;
  }

  function refreshLiquid() {
    if (!sidebarNavEl) return;
    const activeLink = sidebarLinks.find((link) => link.classList.contains('active'));
    if (!activeLink) return;
    liquidRect = null;
    moveLiquid(activeLink, false);
  }

  function setActiveLink(id) {
    let activeLink = null;
    sidebarLinks.forEach((link) => {
      const active = link.getAttribute('href') === `#${id}`;
      link.classList.toggle('active', active);
      if (active) {
        link.setAttribute('aria-current', 'true');
        activeLink = link;
      } else {
        link.removeAttribute('aria-current');
      }
    });
    if (activeLink && id !== activeLinkId) {
      const hadPrevious = activeLinkId !== null;
      activeLinkId = id;
      moveLiquid(activeLink, hadPrevious);
    }
  }

  let resizeTick = 0;
  window.addEventListener('resize', () => {
    if (resizeTick) return;
    resizeTick = window.requestAnimationFrame(() => {
      resizeTick = 0;
      refreshLiquid();
    });
  }, { passive: true });



  const menuBtn = document.getElementById('menu-toggle');
  function setNavOpen(open) {
    document.body.classList.toggle('nav-open', open);
    menuBtn?.setAttribute('aria-expanded', String(open));
  }

  menuBtn?.addEventListener('click', () => {
    setNavOpen(!document.body.classList.contains('nav-open'));
  });

  sidebarLinks.forEach((link) => {
    link.addEventListener('click', () => setNavOpen(false));
  });

  document.addEventListener('click', (event) => {
    if (!document.body.classList.contains('nav-open')) return;
    const target = event.target;
    if (!(target instanceof Element)) return;
    if (!target.closest('.sidebar') && !target.closest('#menu-toggle')) {
      setNavOpen(false);
    }
  });

  document.addEventListener('keydown', (event) => {
    if (event.key === 'Escape') setNavOpen(false);
  });

  const searchInput = document.getElementById('doc-search');
  const searchBanner = document.getElementById('search-banner');
  const searchEmpty = document.getElementById('search-empty');
  const searchNav = document.querySelector('.sidebar nav');
  const searchSidebarEmpty = document.querySelector('.sidebar-empty');
  const searchIndex = sections.map((section) => ({
    section,
    id: section.id,
    title: section.querySelector('h2')?.textContent || section.id,
    haystack: section.textContent.toLowerCase(),
    link: sidebarLinks.find((l) => l.getAttribute('href') === `#${section.id}`),
  }));

  function applySearch() {
    if (!searchInput) return;
    const query = searchInput.value.trim().toLowerCase();
    if (!query) {
      document.body.classList.remove('searching');
      searchIndex.forEach((item) => {
        item.section.classList.remove('search-hidden');
        item.link?.removeAttribute('hidden');
      });
      if (searchBanner) searchBanner.style.display = 'none';
      if (searchEmpty) searchEmpty.style.display = 'none';
      if (searchNav) searchNav.hidden = false;
      if (searchSidebarEmpty) searchSidebarEmpty.style.display = 'none';
      refreshLiquid();
      return;
    }

    const terms = query.split(/\s+/).filter(Boolean);
    const matches = searchIndex.filter((item) => terms.every((term) => item.haystack.includes(term)));
    const matchIds = new Set(matches.map((m) => m.id));
    document.body.classList.add('searching');
    searchIndex.forEach((item) => {
      const match = matchIds.has(item.id);
      item.section.classList.toggle('search-hidden', !match);
      if (item.link) item.link.hidden = !match;
    });
    if (searchBanner) {
      searchBanner.style.display = matches.length ? 'block' : 'none';
      searchBanner.textContent = matches.length
        ? `找到 ${matches.length} 个相关章节（按 Enter 跳到第一个结果，Esc 清除筛选）`
        : '';
    }
    if (searchEmpty) searchEmpty.style.display = matches.length ? 'none' : 'block';
    if (searchNav) searchNav.hidden = matches.length === 0;
    if (searchSidebarEmpty) searchSidebarEmpty.style.display = matches.length === 0 ? 'block' : 'none';
  }

  searchInput?.addEventListener('input', applySearch);
  searchInput?.addEventListener('keydown', (event) => {
    if (event.key === 'Escape') {
      searchInput.value = '';
      applySearch();
      searchInput.blur();
    } else if (event.key === 'Enter') {
      event.preventDefault();
      const firstVisible = document.querySelector('.hero:not(.search-hidden), .doc-section:not(.search-hidden)');
      firstVisible?.scrollIntoView({ block: 'start' });
    }
  });

  document.addEventListener('keydown', (event) => {
    if (event.key !== '/' || event.metaKey || event.ctrlKey || event.altKey) return;
    const active = document.activeElement;
    if (active && (active.tagName === 'INPUT' || active.tagName === 'TEXTAREA' || active.isContentEditable)) return;
    if (!searchInput || getComputedStyle(searchInput).display === 'none' || !searchInput.offsetParent) return;
    event.preventDefault();
    searchInput.focus();
  });

  const cliFilter = document.getElementById('cli-filter');
  const cliRows = Array.from(document.querySelectorAll('#cli-table tbody tr'));
  const cliCount = document.getElementById('cli-count');
  cliFilter?.addEventListener('input', () => {
    const q = cliFilter.value.trim().toLowerCase();
    let shown = 0;
    cliRows.forEach((row) => {
      const match = !q || row.textContent.toLowerCase().includes(q);
      row.hidden = !match;
      if (match) shown += 1;
    });
    if (cliCount) cliCount.textContent = `${shown} / ${cliRows.length} 条`;
  });

  const progressEl = document.getElementById('scroll-progress');
  const backTopBtn = document.getElementById('back-to-top');
  let ticking = false;

  function updateOnScroll() {
    ticking = false;
    const doc = document.documentElement;
    const maxScroll = doc.scrollHeight - window.innerHeight;
    if (progressEl) {
      const pct = maxScroll > 0 ? Math.min(100, Math.max(0, (window.scrollY / maxScroll) * 100)) : 0;
      progressEl.style.width = `${pct.toFixed(2)}%`;
    }
    backTopBtn?.classList.toggle('visible', window.scrollY > 600);

    if (sections.length) {
      const anchorY = window.innerHeight * 0.35 < 280 ? 130 : 240;
      let currentId = sections[0].id;
      if (window.scrollY + window.innerHeight >= doc.scrollHeight - 4) {
        currentId = sections[sections.length - 1].id;
      } else {
        for (const sec of sections) {
          if (sec.getBoundingClientRect().top <= anchorY) currentId = sec.id;
          else break;
        }
      }
      setActiveLink(currentId);
    }
  }

  window.addEventListener('scroll', () => {
    if (!ticking) {
      ticking = true;
      window.requestAnimationFrame(updateOnScroll);
    }
  }, { passive: true });
  updateOnScroll();

  backTopBtn?.addEventListener('click', () => {
    window.scrollTo({ top: 0, behavior: prefersReducedMotion() ? 'auto' : 'smooth' });
  });

  function openDetailsForHash() {
    const id = decodeURIComponent((window.location.hash || '').replace(/^#/, ''));
    if (!id) return;
    const target = document.getElementById(id);
    if (target && target.tagName === 'DETAILS') target.open = true;
  }

  document.addEventListener('click', (event) => {
    const link = event.target instanceof Element ? event.target.closest('a[href^="#"]') : null;
    if (!link) return;
    const id = decodeURIComponent(link.getAttribute('href').slice(1));
    const target = id ? document.getElementById(id) : null;
    if (target && target.tagName === 'DETAILS') target.open = true;
  });
  window.addEventListener('hashchange', openDetailsForHash);
  openDetailsForHash();

  if ('IntersectionObserver' in window && !prefersReducedMotion()) {
    const revealSections = Array.from(document.querySelectorAll('.doc-section'));
    revealSections.forEach((section) => section.classList.add('reveal'));
    const observer = new IntersectionObserver((entries) => {
      entries.forEach((entry) => {
        if (entry.isIntersecting) {
          entry.target.classList.add('is-visible');
          observer.unobserve(entry.target);
        }
      });
    }, { rootMargin: '0px 0px -6% 0px', threshold: 0.03 });
    revealSections.forEach((section) => observer.observe(section));
    window.requestAnimationFrame(() => {
      revealSections.forEach((section) => {
        const rect = section.getBoundingClientRect();
        if (rect.top < window.innerHeight * 0.92) {
          section.classList.add('is-visible');
          observer.unobserve(section);
        }
      });
    });
  }
})();
