/* Rádió Nyócker: the record library and its player. No third-party player or images: audio and covers
   are the files artists send us (tracks[].url, cover), and an album without its own cover gets one drawn here.
   Albums whose songs haven't arrived yet are listed with their tracklist and wait for their files.

   Radio.mount({ root, dock, releases, places, openPlace, openOutside }) once; Radio.play(index) from elsewhere. */
const Radio = (() => {
  const esc = (s) => String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
  const clock = (s) => (Number.isFinite(s) && s > 0 ? `${Math.floor(s / 60)}:${String(Math.floor(s % 60)).padStart(2, "0")}` : "0:00");
  const okURL = (u) => typeof u === "string" && (/^https:\/\//.test(u) || /^[\w./-]+\.(mp3|m4a|wav|ogg)$/i.test(u));
  const playable = (r) => (r.tracks || []).length > 0 && r.tracks.every((t) => okURL(t.url));
  const label = (r) => r.label || "Self-released";
  const icon = {
    play: '<svg viewBox="0 0 24 24"><path d="M7 4.5v15l12.5-7.5z"/></svg>',
    pause: '<svg viewBox="0 0 24 24"><path d="M6 4h4.5v16H6zM13.5 4H18v16h-4.5z"/></svg>',
    prev: '<svg viewBox="0 0 24 24"><path d="M5 4h2.5v16H5zM20 4v16L8.5 12z"/></svg>',
    next: '<svg viewBox="0 0 24 24"><path d="M16.5 4H19v16h-2.5zM4 4l11.5 8L4 20z"/></svg>',
  };

  /* ---------- Covers drawn from the record itself, until the artist's own arrives ---------- */
  const hash = (s) => [...s].reduce((h, c) => (h * 31 + c.charCodeAt(0)) >>> 0, 7);
  const lines = (text, width) => {
    const out = [];
    for (const word of text.split(/\s+/)) {
      const last = out[out.length - 1];
      if (last && (last + " " + word).length <= width) out[out.length - 1] = last + " " + word;
      else out.push(word);
    }
    return out.slice(0, 5);
  };
  function drawnCover(r) {
    const h = hash(r.id || r.release), c = r.color || "#CC9F53", ink = "#16171A", paper = "#F2EFE6";
    const title = esc(r.release), artist = esc(r.artist.toUpperCase());
    const text = (t, x, y, size, fill, weight = 800, anchor = "start") =>
      `<text x="${x}" y="${y}" font-size="${size}" font-weight="${weight}" fill="${fill}" text-anchor="${anchor}" font-family="-apple-system,system-ui,Helvetica,sans-serif">${t}</text>`;
    const title_ = (x, y, width, fill, anchor) => {
      const ls = lines(r.release, width), size = ls.length > 3 ? 26 : ls.length > 1 ? 34 : 42;
      return ls.map((l, i) => text(esc(l), x, y + i * size * 1.02, size, fill, 800, anchor)).join("");
    };
    let art;
    switch (h % 4) {
      case 0: // A colour field with the title set large
        art = `<rect width="300" height="300" fill="${c}"/><rect y="236" width="300" height="64" fill="${ink}" opacity=".9"/>
          ${title_(20, 56, 11, ink, "start")}${text(artist, 20, 274, 15, paper, 700)}`;
        break;
      case 1: // A record on black, its label in the record's colour
        art = `<rect width="300" height="300" fill="${ink}"/><circle cx="196" cy="186" r="128" fill="#0b0b0d"/>
          ${[112, 96, 80].map((rr) => `<circle cx="196" cy="186" r="${rr}" fill="none" stroke="#2a2c31" stroke-width="1"/>`).join("")}
          <circle cx="196" cy="186" r="46" fill="${c}"/><circle cx="196" cy="186" r="4" fill="${ink}"/>
          ${title_(20, 44, 12, paper, "start")}${text(artist, 20, 280, 13, c, 700)}`;
        break;
      case 2: // Bands of the colour, title in a paper box
        art = `<rect width="300" height="300" fill="${c}"/>${[0, 1, 2, 3, 4, 5].map((i) =>
          `<rect y="${i * 50}" width="300" height="25" fill="${ink}" opacity="${0.06 + i * 0.05}"/>`).join("")}
          <rect x="18" y="150" width="264" height="132" fill="${paper}"/>
          ${title_(32, 190, 14, ink, "start")}${text(artist, 32, 270, 12, ink, 700)}`;
        break;
      default: // A grid of squares, some filled
        art = `<rect width="300" height="300" fill="${paper}"/>${Array.from({ length: 16 }, (_, i) => {
          const on = (h >> i) & 1, x = 20 + (i % 4) * 66, y = 20 + Math.floor(i / 4) * 44;
          return on ? `<rect x="${x}" y="${y}" width="58" height="36" fill="${i % 3 ? c : ink}"/>` : "";
        }).join("")}<rect y="196" width="300" height="104" fill="${ink}"/>
          ${title_(20, 234, 15, paper, "start")}${text(artist, 20, 286, 12, c, 700)}`;
    }
    return `<svg viewBox="0 0 300 300" role="img" aria-label="${title}, ${esc(r.artist)}">${art}</svg>`;
  }
  const cover = (r, tag = "") =>
    `<span class="r-cover">${okURL(r.cover) ? `<img src="${esc(r.cover)}" alt="" style="width:100%;height:100%;object-fit:cover">` : drawnCover(r)}${tag}</span>`;

  /* ---------- State ---------- */
  let releases = [], root, dock, opts = {};
  const view = { shelf: "albums", filter: null, open: null, q: "" };
  const now = { i: -1, t: 0, queue: [] };
  const audio = new Audio();
  audio.preload = "metadata";
  const current = () => releases[now.i];
  const song = () => current()?.tracks[now.t];

  /* ---------- Playing ---------- */
  function play(i, t = 0, queue) {
    const r = releases[i];
    if (!r || !playable(r)) { open(i); return; }
    if (queue) now.queue = queue;
    if (!now.queue.includes(i)) now.queue = order();
    Object.assign(now, { i, t });
    audio.src = r.tracks[t].url;
    audio.play().catch(() => {});
    session();
    render(); renderDock();
  }
  function toggle() {
    if (now.i < 0) { const first = order().find((i) => playable(releases[i])); if (first !== undefined) play(first); return; }
    if (audio.paused) audio.play().catch(() => {}); else audio.pause();
  }
  /** Next song; after the last, the next album that can play, in the list it was started from. */
  function step(by) {
    const r = current();
    if (!r) return;
    const t = now.t + by;
    if (t >= 0 && t < r.tracks.length) return play(now.i, t);
    if (by < 0) { audio.currentTime = 0; return; }
    const q = now.queue.filter((i) => playable(releases[i]));
    if (!q.length) return;
    play(q[(q.indexOf(now.i) + 1) % q.length], 0);
  }
  function back() { if (audio.currentTime > 3 || now.t === 0) audio.currentTime = 0; else step(-1); }
  function stop() { audio.pause(); audio.removeAttribute("src"); now.i = -1; render(); renderDock(); }

  function session() {
    if (!("mediaSession" in navigator) || !song()) return;
    navigator.mediaSession.metadata = new MediaMetadata({ title: song().title, artist: current().artist, album: current().release,
      artwork: okURL(current().cover) ? [{ src: current().cover, sizes: "512x512" }] : [] });
    const set = (a, f) => { try { navigator.mediaSession.setActionHandler(a, f); } catch {} };
    set("play", () => audio.play()); set("pause", () => audio.pause());
    set("previoustrack", back); set("nexttrack", () => step(1));
  }

  /* ---------- Lists ---------- */
  const byName = (a, b) => a.localeCompare(b, "hu", { sensitivity: "base" });
  function order() {
    const q = view.q.trim().toLowerCase();
    return releases.map((_, i) => i).filter((i) => {
      const r = releases[i];
      if (view.filter?.artist && r.artist !== view.filter.artist) return false;
      if (view.filter?.label && label(r) !== view.filter.label) return false;
      return !q || `${r.artist} ${r.release} ${label(r)}`.toLowerCase().includes(q);
    }).sort((a, b) => byName(releases[a].artist, releases[b].artist) || (releases[b].year || 0) - (releases[a].year || 0));
  }
  const group = (key) => Object.entries(releases.reduce((g, r, i) => ((g[key(r)] ||= []).push(i), g), {}));

  function card(i) {
    const r = releases[i], on = now.i === i;
    const tag = on ? `<i class="r-tag on">${audio.paused ? "PAUSED" : "ON AIR"}</i>` : playable(r) ? "" : '<i class="r-tag">SOON</i>';
    return `<button class="r-card" data-open="${i}">${cover(r, tag)}<b>${esc(r.release)}</b><small>${esc(r.artist)}${r.year ? ` · ${r.year}` : ""}</small></button>`;
  }

  function library() {
    const ready = releases.filter(playable).length;
    const head = `<div class="r-head"><h2 class="r-title">Rádió Nyócker</h2><span class="r-fm">8.8 FM</span></div>
      <div class="r-sub">${group((r) => r.artist).length} artists · ${group(label).length} labels · ${releases.length} albums${ready < releases.length ? ` · ${ready} on air` : ""}</div>
      <div class="r-seg" role="tablist">${["albums", "artists", "labels"].map((s) =>
        `<button role="tab" aria-selected="${view.shelf === s}" class="${view.shelf === s ? "on" : ""}" data-shelf="${s}">${s[0].toUpperCase() + s.slice(1)}</button>`).join("")}</div>`;
    if (!releases.length) return `${head}<div class="r-empty">New albums are on their way, sent to us by the artists themselves.</div>`;
    if (view.shelf === "artists") {
      return head + group((r) => r.artist).sort((a, b) => byName(a[0], b[0])).map(([name, is]) =>
        `<button class="r-row" data-artist="${esc(name)}">${cover(releases[is[0]])}<span><b>${esc(name)}</b>
          <small>${is.length === 1 ? "1 album" : `${is.length} albums`} · ${esc([...new Set(is.map((i) => label(releases[i])))].join(", "))}</small></span>›</button>`).join("");
    }
    if (view.shelf === "labels") {
      return head + group(label).sort((a, b) => (a[0] === "Self-released") - (b[0] === "Self-released") || b[1].length - a[1].length || byName(a[0], b[0]))
        .map(([name, is]) => `<button class="r-label" data-label="${esc(name)}"><h3>${esc(name)}<small>${is.length} rel. · ${new Set(is.map((i) => releases[i].artist)).size} artists</small></h3>
          <div class="r-strip">${is.slice(0, 4).map((i) => cover(releases[i])).join("")}${is.length > 4 ? `<span class="r-more">+${is.length - 4}</span>` : ""}</div></button>`).join("");
    }
    const f = view.filter;
    return `${head}<input class="r-search" type="search" placeholder="Search artists, albums, labels" value="${esc(view.q)}" aria-label="Search the radio">
      ${f ? `<div class="r-filter"><span>${esc(f.artist || f.label)}</span><button class="r-chip" data-clear>✕ All albums</button></div>` : ""}
      <div class="r-grid">${order().map(card).join("") || '<div class="r-empty" style="grid-column:1/-1">Nothing matches.</div>'}</div>`;
  }

  function album(i) {
    const r = releases[i], ready = playable(r), here = now.i === i, playing = here && !audio.paused;
    const total = (r.tracks || []).reduce((s, t) => s + (t.seconds || 0), 0);
    const s = here ? song() : r.tracks?.[0];
    const more = releases.map((_, j) => j).filter((j) => j !== i && (label(releases[j]) === label(r) && label(r) !== "Self-released" || releases[j].artist === r.artist));
    const places = (r.heard || []).map((h) => [h.spot, opts.places?.(h.spot)]).filter(([, n]) => n);
    return `<div class="r-album">
      <button class="r-back" data-home>‹ Library</button>
      <h2>${esc(r.release)}</h2>
      <div class="r-by">by <button data-artist="${esc(r.artist)}">${esc(r.artist)}</button></div>
      ${cover(r)}
      <div class="r-player">
        <button class="r-big" data-toggle="${i}" ${ready ? "" : "disabled"} aria-label="${playing ? "Pause" : "Play"}">${playing ? icon.pause : icon.play}</button>
        <div class="r-pmain">
          <div class="r-pline"><b>${esc(s?.title || r.release)}</b><span class="r-time" data-time>${here ? `${clock(audio.currentTime)} / ${clock(audio.duration || s?.seconds)}` : clock(s?.seconds)}</span></div>
          <div class="r-bar" data-seek="${i}" role="slider" aria-label="Position in song" tabindex="0"><span class="r-fill" data-fill style="width:${here && audio.duration ? (audio.currentTime / audio.duration) * 100 : 0}%"></span></div>
        </div>
        <div class="r-ctls"><button class="r-ctl" data-back ${here ? "" : "disabled"} aria-label="Previous song">${icon.prev}</button><button class="r-ctl" data-next ${here ? "" : "disabled"} aria-label="Next song">${icon.next}</button></div>
      </div>
      ${ready ? "" : '<div class="r-wait">The songs are on their way from the artist. Until they arrive you can browse the record here.</div>'}
      <div class="r-tracks">${(r.tracks || []).map((t, n) => `<button class="r-track${here && now.t === n ? " on" : ""}" data-track="${i}:${n}" ${ready ? "" : "disabled"}>
        <span class="r-tplay">${here && now.t === n && !audio.paused ? icon.pause : icon.play}</span><span class="n">${n + 1}.</span><span class="t">${esc(t.title)}</span><span class="d">${clock(t.seconds)}</span></button>`).join("")}</div>
      <div class="r-meta">${esc([label(r), r.year, r.tracks?.length ? `${r.tracks.length} tracks · ${Math.round(total / 60)} min` : ""].filter(Boolean).join(" · "))}</div>
      <p class="r-blurb">${esc((r.meta || "").replace(/^\d{4}\.\s*/, ""))}</p>
      ${r.heard?.length ? `<div class="r-heard"><h4>HEARD LIVE IN THE DISTRICT</h4>${r.heard.map((h) => `<p>${esc(h.note)}${h.source ? ` (${esc(h.source)})` : ""}</p>`).join("")}
        <div class="r-places">${places.map(([id, n]) => `<button class="r-place" data-place="${esc(id)}">📍 ${esc(n)}</button>`).join("")}</div></div>` : ""}
      <div class="r-rights">${esc(r.rights || (ready ? "Played on Nyócker with the artist's permission." : "Plays on Nyócker once the artist sends the files."))}</div>
      ${okURL(r.url) && /^https:/.test(r.url) ? `<a class="r-link" href="${esc(r.url)}" data-outside target="_blank" rel="noopener">Artist's page ↗</a>` : ""}
      ${more.length ? `<div class="r-also"><h4>MORE FROM ${esc(label(r) !== "Self-released" ? label(r).toUpperCase() : r.artist.toUpperCase())}</h4><div class="r-shelf">${more.map(card).join("")}</div></div>` : ""}
    </div>`;
  }

  /* ---------- Drawing ---------- */
  function render() {
    if (!root) return;
    const y = root.scrollTop, focus = document.activeElement?.classList.contains("r-search");
    root.innerHTML = `<div class="r">${view.open !== null ? album(view.open) : library()}</div>`;
    root.scrollTop = y;
    if (focus) { const s = root.querySelector(".r-search"); s.focus(); s.setSelectionRange(s.value.length, s.value.length); }
  }
  function open(i) { view.open = i; render(); root.scrollTop = 0; }

  function renderDock() {
    if (!dock) return;
    const r = current() || releases.find(playable);
    dock.hidden = !r;
    if (!r) return;
    const on = now.i >= 0, playing = on && !audio.paused;
    dock.innerHTML = `<div class="r-dock"><div class="r-dline"><span class="r-fill" data-fill style="width:${on && audio.duration ? (audio.currentTime / audio.duration) * 100 : 0}%"></span></div>
      ${cover(r)}<button class="r-now" data-open="${releases.indexOf(r)}"><i class="${playing ? "on" : ""}">${playing ? "ON AIR" : "RÁDIÓ NYÓCKER"}</i><b>${esc(on ? song().title : r.release)}</b><small>${esc(r.artist)}</small></button>
      <button class="r-ctl" data-back aria-label="Previous song">${icon.prev}</button>
      <button class="r-big" data-toggle="${releases.indexOf(r)}" aria-label="${playing ? "Pause" : "Play"}">${playing ? icon.pause : icon.play}</button>
      <button class="r-ctl" data-next aria-label="Next song">${icon.next}</button></div>`;
  }

  function tick() {
    const here = now.i >= 0 ? audio : null;
    const pct = here && audio.duration ? (audio.currentTime / audio.duration) * 100 : 0;
    document.querySelectorAll("[data-fill]").forEach((f) => {
      const bar = f.closest("[data-seek]");
      if (!bar || +bar.dataset.seek === now.i) f.style.width = `${pct}%`;
    });
    const t = root?.querySelector("[data-time]");
    if (t && view.open === now.i) t.textContent = `${clock(audio.currentTime)} / ${clock(audio.duration || song()?.seconds)}`;
  }

  /* ---------- Input ---------- */
  function click(e) {
    const b = e.target.closest("button, a, [data-seek]");
    if (!b) return;
    const d = b.dataset;
    if (d.outside !== undefined && opts.openOutside) { e.preventDefault(); opts.openOutside(b.href); return; }
    if (d.shelf) { Object.assign(view, { shelf: d.shelf, filter: null, open: null }); render(); }
    else if (d.open !== undefined) { if (b.closest(".r-dock") && opts.showRadio) opts.showRadio(); open(+d.open); }
    else if (d.home !== undefined) { view.open = null; render(); }
    else if (d.clear !== undefined) { view.filter = null; render(); }
    else if (d.artist !== undefined) { Object.assign(view, { filter: { artist: d.artist }, shelf: "albums", open: null }); render(); }
    else if (d.label !== undefined) { Object.assign(view, { filter: { label: d.label }, shelf: "albums", open: null }); render(); }
    else if (d.toggle !== undefined) { +d.toggle === now.i ? toggle() : play(+d.toggle, 0, view.open !== null ? undefined : order()); }
    else if (d.track) { const [i, t] = d.track.split(":").map(Number); i === now.i && t === now.t ? toggle() : play(i, t); }
    else if (d.back !== undefined) back();
    else if (d.next !== undefined) step(1);
    else if (d.place && opts.openPlace) opts.openPlace(d.place);
  }
  function seek(e) {
    const bar = e.target.closest("[data-seek]");
    if (!bar || +bar.dataset.seek !== now.i || !audio.duration) return;
    const box = bar.getBoundingClientRect();
    audio.currentTime = Math.min(Math.max((e.clientX - box.left) / box.width, 0), 1) * audio.duration;
    tick();
  }

  audio.addEventListener("timeupdate", tick);
  audio.addEventListener("loadedmetadata", tick);
  audio.addEventListener("ended", () => step(1));
  ["play", "pause"].forEach((ev) => audio.addEventListener(ev, () => { render(); renderDock(); }));

  function mount(o) {
    opts = o;
    releases = o.releases || [];
    root = o.root; dock = o.dock;
    for (const el of [root, dock].filter(Boolean)) {
      el.addEventListener("click", click);
      el.addEventListener("pointerdown", seek);
    }
    root.addEventListener("input", (e) => { if (e.target.classList.contains("r-search")) { view.q = e.target.value; render(); } });
    root.addEventListener("keydown", (e) => {
      const bar = e.target.closest?.("[data-seek]");
      if (bar && +bar.dataset.seek === now.i && (e.key === "ArrowRight" || e.key === "ArrowLeft")) audio.currentTime += e.key === "ArrowRight" ? 5 : -5;
    });
    render(); renderDock();
  }

  return { mount, play: (i) => play(i), open, render, renderDock, playable, cover };
})();
