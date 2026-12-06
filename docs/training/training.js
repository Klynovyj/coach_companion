// Trainingsplanung im Browser: Übungen (mit Skizze) und Einheiten.
// Zugriff über den Trainer-Link (Token im Hash), Daten liegen in der Cloud und
// synchronisieren mit der App. Alle Trainer des Teams sehen und ändern alles;
// eine Einheit merkt sich, wer sie angelegt hat (created_by).
(() => {
  'use strict';

  // ───────────────────────── Grundlagen ─────────────────────────
  const $ = (s, r = document) => r.querySelector(s);
  const esc = (v) => String(v ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  const f = (n) => (Math.round(n * 10) / 10).toString();
  const uid = () => (crypto.randomUUID ? crypto.randomUUID() : 'w' + Date.now().toString(36) + Math.random().toString(36).slice(2, 8));
  const parse = (v, fb) => {
    if (v == null || v === '') return fb;
    if (typeof v !== 'string') return v;
    try { return JSON.parse(v); } catch { return fb; }
  };
  const clone = (o) => JSON.parse(JSON.stringify(o));
  const PRESET_CATS = ['Taktik', 'Standards', 'Laufintensiv', 'Technik', 'Torschuss', 'Passspiel', 'Spielform', 'Aufwärmen', 'Koordination'];
  const FIELDS = [['full', 'Ganzes Feld (quer)'], ['full_v', 'Ganzes Feld (hoch)'], ['half', 'Halbfeld'], ['box', 'Strafraum / Kasten']];
  const TOOLS = [
    ['select', 'Auswahl', '↖'], ['player', 'Spieler', '●'], ['cone', 'Hütchen', '▲'], ['goal', 'Tor', '▭'],
    ['ball', 'Ball', '◯'], ['arrow', 'Pfeil', '➚'], ['zone', 'Zone', '▢'], ['text', 'Text', 'T'],
  ];
  const TYPE_LABEL = { player: 'Spieler', cone: 'Hütchen', goal: 'Tor', ball: 'Ball', text: 'Text', arrow: 'Pfeil', zone: 'Zone' };
  const DEFAULT_COLOR = { player: '#1565C0', cone: '#EF6C00', goal: '#FFFFFF', ball: '#FFFFFF', text: '#FFFFFF', arrow: '#FACC15', zone: '#FACC15' };
  const SNAP = 1 / 16;
  const W = 1000;       // Skizzen-Breite in Einheiten
  const MARGIN = 40;    // Rand um das Feld (Auslauf)
  const ERR = {
    invalid: 'Link ungültig – bitte den aktuellen Trainer-Link öffnen.',
    in_use: 'Die Übung steckt in einer Einheit. Bitte stattdessen archivieren.',
    forbidden: 'Keine Berechtigung für diesen Datensatz.',
    not_found: 'Nicht gefunden – evtl. schon gelöscht. Bitte neu laden.',
    bad_id: 'Ungültige ID.',
    bad_items: 'Ungültige Positionen.',
    bad_item: 'Eine Position ist unvollständig.',
    bad_exercise: 'Eine Übung der Einheit existiert nicht mehr. Bitte neu hinzufügen.',
  };

  // ───────────────────────── Feld-Geometrie (wie lib/widgets/pitch_geometry.dart) ─────────────────────────
  const PITCH = (() => {
    const baseFull = {
      aspect: 68 / 105, stripes: 20,
      rects: [[0, 0, 1, 1], [0.2, 0, 0.6, 0.15], [0.35, 0, 0.3, 0.05], [0.2, 0.85, 0.6, 0.15], [0.35, 0.95, 0.3, 0.05]],
      lines: [[0, 0.5, 1, 0.5]],
      circles: [[0.5, 0.5, 0.1], [0.5, 0.5, 0.004], [0.5, 0.1, 0.005], [0.5, 0.9, 0.005]],
      arcs: [[0.5, 0.1, 0.1, 30, 150], [0.5, 0.9, 0.1, 210, 330]],
    };
    const baseBox = { aspect: 1.4, stripes: 12, rects: [], lines: [], circles: [], arcs: [] };
    const extendedHalf = () => {
      const s = 10 / 17;
      return {
        aspect: 68 / 89.25, stripes: 17,
        rects: [[0, 0, 1, 1], [0.2, 0, 0.6, 0.3 * s], [0.35, 0, 0.3, 0.1 * s]],
        lines: [[0, s, 1, s]],
        circles: [[0.5, 0.2 * s, 0.008], [0.5, s, 0.2 * s], [0.5, s, 0.005]],
        arcs: [[0.5, 0.2 * s, 0.2 * s, 30, 150]],
      };
    };
    const cw = (x, y) => [1 - y, x];
    const rotateCW = (g) => {
      const a = g.aspect;
      const rr = (r) => r / a;
      return {
        aspect: 1 / a,
        stripes: g.stripes,
        rects: g.rects.map(([x, y, w, h]) => {
          const cs = [cw(x, y), cw(x + w, y), cw(x, y + h), cw(x + w, y + h)];
          const xs = cs.map((c) => c[0]), ys = cs.map((c) => c[1]);
          const minx = Math.min(...xs), miny = Math.min(...ys);
          return [minx, miny, Math.max(...xs) - minx, Math.max(...ys) - miny];
        }),
        lines: g.lines.map(([x1, y1, x2, y2]) => { const p = cw(x1, y1), q = cw(x2, y2); return [p[0], p[1], q[0], q[1]]; }),
        circles: g.circles.map(([cx, cy, r]) => { const p = cw(cx, cy); return [p[0], p[1], rr(r)]; }),
        arcs: g.arcs.map(([cx, cy, r, s, e]) => { const p = cw(cx, cy); return [p[0], p[1], rr(r), (s + 90) % 360, (e + 90) % 360]; }),
      };
    };
    const get = (field) => {
      switch (field) {
        case 'full_v': return baseFull;
        case 'half': return extendedHalf();
        case 'box': return baseBox;
        default: return rotateCW(baseFull);
      }
    };
    return { get };
  })();

  // ───────────────────────── Skizzen-Rendering ─────────────────────────
  const fieldH = (field) => W / PITCH.get(field).aspect;

  function pitchSvg(g, H) {
    let s = `<rect x="${-MARGIN}" y="${-MARGIN}" width="${W + 2 * MARGIN}" height="${H + 2 * MARGIN}" fill="#4D6E47"/>`;
    const bh = H / g.stripes;
    for (let i = 0; i < g.stripes; i++) {
      s += `<rect x="0" y="${f(i * bh)}" width="${W}" height="${f(bh + 0.5)}" fill="${i % 2 ? '#6CA15B' : '#80B270'}"/>`;
    }
    const line = 'fill="none" stroke="#FFFFFF" stroke-width="3" stroke-opacity=".92"';
    for (const [x, y, w, h] of g.rects) s += `<rect x="${f(x * W)}" y="${f(y * H)}" width="${f(w * W)}" height="${f(h * H)}" ${line}/>`;
    for (const [x1, y1, x2, y2] of g.lines) s += `<line x1="${f(x1 * W)}" y1="${f(y1 * H)}" x2="${f(x2 * W)}" y2="${f(y2 * H)}" stroke="#FFFFFF" stroke-width="3" stroke-opacity=".92"/>`;
    for (const [cx, cy, r] of g.circles) {
      const dot = r < 0.01;
      s += `<circle cx="${f(cx * W)}" cy="${f(cy * H)}" r="${f(r * H)}" ${dot ? 'fill="#FFFFFF"' : line}/>`;
    }
    for (const [cx, cy, r, st, en] of g.arcs) s += `<path d="${arcPath(cx, cy, r, st, en, H)}" ${line}/>`;
    return s;
  }

  function arcPath(cx, cy, r, st, en, H) {
    const R = r * H;
    const p = (deg) => [cx * W + R * Math.cos((deg * Math.PI) / 180), cy * H + R * Math.sin((deg * Math.PI) / 180)];
    const [x1, y1] = p(st), [x2, y2] = p(en);
    const large = (((en - st) % 360) + 360) % 360 > 180 ? 1 : 0;
    return `M${f(x1)} ${f(y1)} A${f(R)} ${f(R)} 0 ${large} 1 ${f(x2)} ${f(y2)}`;
  }

  function textOn(col) {
    const m = /^#?([0-9a-f]{6})$/i.exec(col || '');
    if (!m) return '#FFFFFF';
    const n = parseInt(m[1], 16);
    const r = (n >> 16) & 255, g = (n >> 8) & 255, b = n & 255;
    return (0.299 * r + 0.587 * g + 0.114 * b) / 255 > 0.6 ? '#111111' : '#FFFFFF';
  }

  function arrowGeom(e, H) {
    const p0 = [e.x * W, e.y * H];
    const p1 = [(e.x2 ?? e.x) * W, (e.y2 ?? e.y) * H];
    const dx = p1[0] - p0[0], dy = p1[1] - p0[1];
    const L = Math.hypot(dx, dy) || 1;
    const nx = -dy / L, ny = dx / L;
    const k = e.curve || 0;
    const c = [(p0[0] + p1[0]) / 2 + nx * k * L, (p0[1] + p1[1]) / 2 + ny * k * L];
    const at = (t, off = 0) => [
      (1 - t) * (1 - t) * p0[0] + 2 * (1 - t) * t * c[0] + t * t * p1[0] + nx * off,
      (1 - t) * (1 - t) * p0[1] + 2 * (1 - t) * t * c[1] + t * t * p1[1] + ny * off,
    ];
    return { p0, p1, c, nx, ny, L, k, at };
  }

  function headPath(tip, from, size) {
    const hx = tip[0] - from[0], hy = tip[1] - from[1];
    const hl = Math.hypot(hx, hy) || 1;
    const ux = hx / hl, uy = hy / hl;
    const bx = tip[0] - ux * size, by = tip[1] - uy * size;
    const px = -uy * size * 0.5, py = ux * size * 0.5;
    return `M${f(tip[0])} ${f(tip[1])} L${f(bx + px)} ${f(by + py)} L${f(bx - px)} ${f(by - py)} Z`;
  }

  function elSvg(e, i, H, selected) {
    const X = (v) => v * W, Y = (v) => v * H;
    const col = e.color || DEFAULT_COLOR[e.type] || '#FFFFFF';
    const op = e.opacity == null ? 1 : e.opacity;
    const sz = e.size || 1;
    const rot = e.rotation ? ` transform="rotate(${e.rotation} ${f(X(e.x))} ${f(Y(e.y))})"` : '';
    let body = '';
    let outline = '';
    const dash = 'fill="none" stroke="#FFFFFF" stroke-width="2" stroke-dasharray="6 5" pointer-events="none"';
    switch (e.type) {
      case 'player': {
        const r = 22 * sz;
        body = `<circle cx="${f(X(e.x))}" cy="${f(Y(e.y))}" r="${f(r + 14)}" fill="transparent"/>` +
          `<circle cx="${f(X(e.x))}" cy="${f(Y(e.y))}" r="${f(r)}" fill="${col}" stroke="#0b0f17" stroke-width="2.5"/>` +
          (e.label ? `<text x="${f(X(e.x))}" y="${f(Y(e.y))}" font-size="${f(r * 1.05)}" text-anchor="middle" dominant-baseline="central" font-weight="700" fill="${textOn(col)}" pointer-events="none">${esc(e.label)}</text>` : '');
        if (selected) outline = `<circle cx="${f(X(e.x))}" cy="${f(Y(e.y))}" r="${f(r + 8)}" ${dash}/>`;
        break;
      }
      case 'cone': {
        const s = 14 * sz, cx = X(e.x), cy = Y(e.y);
        body = `<circle cx="${f(cx)}" cy="${f(cy)}" r="${f(22 * sz)}" fill="transparent"/>` +
          `<path d="M${f(cx)} ${f(cy - s)} L${f(cx + s * 0.8)} ${f(cy + s * 0.65)} L${f(cx - s * 0.8)} ${f(cy + s * 0.65)} Z" fill="${col}" stroke="#0b0f17" stroke-width="2"/>`;
        if (selected) outline = `<circle cx="${f(cx)}" cy="${f(cy)}" r="${f(22 * sz)}" ${dash}/>`;
        break;
      }
      case 'goal': {
        const w = 44 * sz, h = 12 * sz, cx = X(e.x), cy = Y(e.y);
        body = `<rect x="${f(cx - w / 2 - 8)}" y="${f(cy - h / 2 - 10)}" width="${f(w + 16)}" height="${f(h + 20)}" fill="transparent"/>` +
          `<rect x="${f(cx - w / 2)}" y="${f(cy - h / 2)}" width="${f(w)}" height="${f(h)}" fill="none" stroke="${col}" stroke-width="5"/>`;
        if (selected) outline = `<rect x="${f(cx - w / 2 - 10)}" y="${f(cy - h / 2 - 12)}" width="${f(w + 20)}" height="${f(h + 24)}" ${dash}/>`;
        break;
      }
      case 'ball': {
        const r = 10 * sz, cx = X(e.x), cy = Y(e.y);
        body = `<circle cx="${f(cx)}" cy="${f(cy)}" r="${f(r + 12)}" fill="transparent"/>` +
          `<circle cx="${f(cx)}" cy="${f(cy)}" r="${f(r)}" fill="${col}" stroke="#111111" stroke-width="2"/>`;
        if (selected) outline = `<circle cx="${f(cx)}" cy="${f(cy)}" r="${f(r + 8)}" ${dash}/>`;
        break;
      }
      case 'text': {
        const fs = 40 * sz;
        body = `<text x="${f(X(e.x))}" y="${f(Y(e.y))}" font-size="${f(fs)}" text-anchor="middle" dominant-baseline="central" font-weight="800" fill="${col}" stroke="#0b0f17" stroke-width="${f(fs / 14)}" paint-order="stroke" style="font-family:Barlow Condensed,system-ui,sans-serif">${esc(e.label || 'Text')}</text>`;
        if (selected) outline = `<rect x="${f(X(e.x) - fs * 2)}" y="${f(Y(e.y) - fs * 0.75)}" width="${f(fs * 4)}" height="${f(fs * 1.5)}" ${dash}/>`;
        break;
      }
      case 'zone': {
        const x0 = Math.min(e.x, e.x2 ?? e.x), x1 = Math.max(e.x, e.x2 ?? e.x);
        const y0 = Math.min(e.y, e.y2 ?? e.y), y1 = Math.max(e.y, e.y2 ?? e.y);
        const fo = e.fillOpacity == null ? 0.25 : e.fillOpacity;
        const fill = e.fill || DEFAULT_COLOR.zone;
        const common = `fill="${fill}" fill-opacity="${fo}" stroke="${e.color || fill}" stroke-width="3" pointer-events="all"`;
        body = e.shape === 'ellipse'
          ? `<ellipse cx="${f(X((x0 + x1) / 2))}" cy="${f(Y((y0 + y1) / 2))}" rx="${f(X(x1 - x0) / 2)}" ry="${f(Y(y1 - y0) / 2)}" ${common}/>`
          : `<rect x="${f(X(x0))}" y="${f(Y(y0))}" width="${f(X(x1 - x0))}" height="${f(Y(y1 - y0))}" ${common}/>`;
        if (selected) outline = `<rect x="${f(X(x0) - 4)}" y="${f(Y(y0) - 4)}" width="${f(X(x1 - x0) + 8)}" height="${f(Y(y1 - y0) + 8)}" ${dash}/>`;
        break;
      }
      case 'arrow': {
        const g = arrowGeom(e, H);
        const sw = e.strokeWidth || 4;
        const type = e.lineType || 'solid';
        let d = '';
        let d2 = '';
        if (type === 'wavy') {
          const n = Math.max(24, Math.round(g.L / 6));
          const amp = sw * 1.6;
          const periods = Math.max(3, Math.round(g.L / 42));
          const pts = [];
          for (let s = 0; s <= n; s++) {
            const t = s / n;
            const p = g.at(t, Math.sin(t * periods * 2 * Math.PI) * amp);
            pts.push(`${f(p[0])} ${f(p[1])}`);
          }
          d = 'M' + pts.join(' L');
        } else if (type === 'double') {
          const o = sw * 1.2 + 2;
          const seg = (off) => `M${f(g.p0[0] + g.nx * off)} ${f(g.p0[1] + g.ny * off)} Q${f(g.c[0] + g.nx * off)} ${f(g.c[1] + g.ny * off)} ${f(g.p1[0] + g.nx * off)} ${f(g.p1[1] + g.ny * off)}`;
          d = seg(o);
          d2 = seg(-o);
        } else {
          d = `M${f(g.p0[0])} ${f(g.p0[1])} Q${f(g.c[0])} ${f(g.c[1])} ${f(g.p1[0])} ${f(g.p1[1])}`;
        }
        const dashAttr = type === 'dashed' ? ` stroke-dasharray="${f(sw * 3)} ${f(sw * 2.2)}"` : '';
        const hs = 16 + sw * 2;
        const endFrom = g.k ? g.c : g.p0;
        const startFrom = g.k ? g.c : g.p1;
        let heads = '';
        if (e.lineEnd === 'arrow') heads += `<path d="${headPath(g.p1, endFrom, hs)}" fill="${col}"/>`;
        if (e.lineStart === 'arrow') heads += `<path d="${headPath(g.p0, startFrom, hs)}" fill="${col}"/>`;
        const hit = `<path d="${d}" fill="none" stroke="transparent" stroke-width="${f(sw + 22)}" pointer-events="stroke"/>`;
        body = hit +
          `<path d="${d}" fill="none" stroke="${col}" stroke-width="${f(sw)}" stroke-linecap="round" stroke-linejoin="round"${dashAttr}/>` +
          (d2 ? `<path d="${d2}" fill="none" stroke="${col}" stroke-width="${f(sw)}" stroke-linecap="round"/>` : '') +
          heads;
        if (selected) outline = `<path d="${d}" fill="none" stroke="#FFFFFF" stroke-width="${f(sw + 8)}" stroke-opacity=".35" pointer-events="none"/>`;
        break;
      }
      default:
        return '';
    }
    return `<g data-i="${i}" opacity="${op}"${rot}>${body}</g>${outline ? `<g data-sel="${i}">${outline}</g>` : ''}`;
  }

  // ───────────────────────── Skizzen-Editor ─────────────────────────
  class Sketch {
    constructor(host, diagram, onChange) {
      this.host = host;
      this.orig = diagram && typeof diagram === 'object' ? clone(diagram) : {};
      this.d = {
        ...this.orig,
        field: this.orig.field || 'full',
        elements: Array.isArray(this.orig.elements) ? clone(this.orig.elements) : [],
      };
      this.onChange = onChange || (() => {});
      this.sel = new Set();
      this.tool = 'select';
      this.snap = true;
      this.undoStack = [];
      this.redoStack = [];
      this.drag = null;
      this.before = null;
      this.moved = false;
      this.live = null;
      this.onKey = (e) => this.key(e);
      document.addEventListener('keydown', this.onKey);
      this.build();
    }

    destroy() { document.removeEventListener('keydown', this.onKey); }

    diagram() { return { ...this.orig, field: this.d.field, elements: clone(this.d.elements) }; }

    emit() { this.onChange(this.diagram()); }

    H() { return fieldH(this.d.field); }

    build() {
      this.host.innerHTML = `
        <div class="sk-tools">
          ${TOOLS.map(([k, l, ic]) => `<button type="button" class="tool" data-tool="${k}" title="${l}">${ic} ${l}</button>`).join('')}
          <select data-field title="Feld">${FIELDS.map(([k, l]) => `<option value="${k}">${l}</option>`).join('')}</select>
          <label class="chk"><input type="checkbox" data-snap checked> Raster</label>
          <button type="button" class="tool" data-act="undo" title="Rückgängig (Strg+Z)">↶</button>
          <button type="button" class="tool" data-act="redo" title="Wiederholen (Strg+Y)">↷</button>
        </div>
        <div class="sk-stage"><svg xmlns="http://www.w3.org/2000/svg" role="img" aria-label="Skizze"></svg></div>
        <div class="sk-ins" data-insp></div>
        <p class="hint">Tippen wählt aus, Ziehen verschiebt, Rahmen ziehen wählt mehrere. Entf löscht, Strg+Z macht rückgängig. Doppeltippen ändert Text oder Nummer.</p>`;
      this.svg = this.host.querySelector('svg');
      this.insp = this.host.querySelector('[data-insp]');
      this.host.querySelector('[data-field]').value = this.d.field;
      this.host.addEventListener('click', (e) => {
        const t = e.target.closest('[data-tool],[data-act]');
        if (!t) return;
        if (t.dataset.tool) this.setTool(t.dataset.tool);
        else if (t.dataset.act === 'undo') this.undo();
        else if (t.dataset.act === 'redo') this.redo();
      });
      this.host.querySelector('[data-field]').addEventListener('change', (e) => {
        this.pushUndo(JSON.stringify(this.d.elements));
        this.d.field = e.target.value;
        this.d.elements = this.d.elements.map((el) => el);
        this.sel.clear();
        this.emit();
        this.renderAll();
      });
      this.host.querySelector('[data-snap]').addEventListener('change', (e) => { this.snap = e.target.checked; });
      this.svg.addEventListener('pointerdown', (e) => this.onDown(e));
      this.svg.addEventListener('pointermove', (e) => this.onMove(e));
      this.svg.addEventListener('pointerup', (e) => this.onUp(e));
      this.svg.addEventListener('pointercancel', (e) => this.onUp(e));
      this.svg.addEventListener('dblclick', (e) => this.onDbl(e));
      this.insp.addEventListener('input', (e) => this.onInspInput(e));
      this.insp.addEventListener('change', (e) => this.onInspChange(e));
      this.insp.addEventListener('click', (e) => {
        const a = e.target.closest('[data-act]');
        if (!a) return;
        const act = a.dataset.act;
        if (act === 'dup') this.duplicate();
        else if (act === 'front') this.zorder(true);
        else if (act === 'back') this.zorder(false);
        else if (act === 'del') this.deleteSel();
      });
      this.renderAll();
    }

    setTool(t) {
      this.tool = t;
      if (t !== 'select') this.sel.clear();
      this.renderAll();
    }

    toNorm(evt) {
      const pt = this.svg.createSVGPoint();
      pt.x = evt.clientX;
      pt.y = evt.clientY;
      const m = this.svg.getScreenCTM();
      if (!m) return { x: 0, y: 0 };
      const p = pt.matrixTransform(m.inverse());
      return { x: p.x / W, y: p.y / this.H() };
    }

    snapV(v) { return this.snap ? Math.round(v / SNAP) * SNAP : v; }
    snapP(p) { return { x: this.snapV(p.x), y: this.snapV(p.y) }; }

    hit(evt) {
      const t = evt.target.closest && evt.target.closest('[data-i]');
      return t ? +t.dataset.i : null;
    }

    pushUndo(snapshot) {
      this.undoStack.push(snapshot);
      if (this.undoStack.length > 100) this.undoStack.shift();
      this.redoStack = [];
    }

    undo() {
      if (!this.undoStack.length) return;
      this.redoStack.push(JSON.stringify(this.d.elements));
      this.d.elements = JSON.parse(this.undoStack.pop());
      this.sel.clear();
      this.emit();
      this.renderAll();
    }

    redo() {
      if (!this.redoStack.length) return;
      this.undoStack.push(JSON.stringify(this.d.elements));
      this.d.elements = JSON.parse(this.redoStack.pop());
      this.sel.clear();
      this.emit();
      this.renderAll();
    }

    onDown(e) {
      if (e.button > 0) return;
      const p = this.toNorm(e);
      const idx = this.hit(e);
      this.before = JSON.stringify(this.d.elements);
      this.moved = false;
      if (this.tool === 'select') {
        if (idx !== null) {
          if (e.shiftKey) {
            if (this.sel.has(idx)) this.sel.delete(idx); else this.sel.add(idx);
          } else if (!this.sel.has(idx)) {
            this.sel = new Set([idx]);
          }
          const orig = {};
          for (const i of this.sel) {
            const el = this.d.elements[i];
            if (el && !el.locked) orig[i] = { x: el.x, y: el.y, x2: el.x2, y2: el.y2 };
          }
          this.drag = { mode: 'move', start: p, orig, primary: idx };
        } else {
          if (!e.shiftKey) this.sel.clear();
          this.drag = { mode: 'marquee', start: p, cur: p, base: new Set(this.sel), shift: e.shiftKey };
        }
      } else if (this.tool === 'text') {
        const label = window.prompt('Text eingeben:', '');
        this.setTool('select');
        if (label && label.trim()) {
          const q = this.snapP(p);
          this.pushUndo(this.before);
          this.d.elements.push({ type: 'text', x: q.x, y: q.y, label: label.trim(), color: DEFAULT_COLOR.text });
          this.sel = new Set([this.d.elements.length - 1]);
          this.emit();
        }
        this.renderAll();
        return;
      } else {
        const q = this.snapP(p);
        const el = { type: this.tool, x: q.x, y: q.y, color: DEFAULT_COLOR[this.tool] };
        if (this.tool === 'arrow') Object.assign(el, { x2: q.x, y2: q.y, lineType: 'solid', lineStart: 'none', lineEnd: 'arrow', strokeWidth: 4 });
        if (this.tool === 'zone') Object.assign(el, { x2: q.x, y2: q.y, shape: 'rect', fill: DEFAULT_COLOR.zone, fillOpacity: 0.25 });
        if (this.tool === 'player') el.label = '';
        this.pushUndo(this.before);
        this.d.elements.push(el);
        this.sel = new Set([this.d.elements.length - 1]);
        this.drag = { mode: 'create', idx: this.d.elements.length - 1, start: q };
      }
      try { this.svg.setPointerCapture(e.pointerId); } catch { /* ignorieren */ }
      this.renderSvg();
    }

    onMove(e) {
      const d = this.drag;
      if (!d) return;
      const p = this.toNorm(e);
      if (d.mode === 'move') {
        let dx = p.x - d.start.x, dy = p.y - d.start.y;
        const o = d.orig[d.primary];
        if (this.snap && o) {
          dx = this.snapV(o.x + dx) - o.x;
          dy = this.snapV(o.y + dy) - o.y;
        }
        if (Math.abs(dx) > 1e-6 || Math.abs(dy) > 1e-6) this.moved = true;
        for (const [i, og] of Object.entries(d.orig)) {
          const el = this.d.elements[+i];
          if (!el) continue;
          el.x = og.x + dx;
          el.y = og.y + dy;
          if (og.x2 != null) { el.x2 = og.x2 + dx; el.y2 = og.y2 + dy; }
        }
      } else if (d.mode === 'create') {
        const el = this.d.elements[d.idx];
        if (el && el.x2 != null) {
          const q = this.snapP(p);
          el.x2 = q.x;
          el.y2 = q.y;
        }
      } else if (d.mode === 'marquee') {
        d.cur = p;
      }
      this.renderSvg();
    }

    onUp(e) {
      const d = this.drag;
      if (!d) return;
      this.drag = null;
      try { this.svg.releasePointerCapture(e.pointerId); } catch { /* ignorieren */ }
      if (d.mode === 'move') {
        if (this.moved) {
          this.pushUndo(this.before);
          this.emit();
        }
      } else if (d.mode === 'create') {
        const el = this.d.elements[d.idx];
        if (el && el.x2 != null && Math.hypot(el.x2 - el.x, (el.y2 ?? el.y) - el.y) < 0.02) {
          el.x2 = el.x + 0.12;
          el.y2 = el.y + (el.type === 'zone' ? 0.12 : 0);
        }
        this.emit();
        this.setTool('select');
      } else if (d.mode === 'marquee') {
        const x0 = Math.min(d.start.x, d.cur.x), x1 = Math.max(d.start.x, d.cur.x);
        const y0 = Math.min(d.start.y, d.cur.y), y1 = Math.max(d.start.y, d.cur.y);
        const hits = new Set(d.shift ? d.base : []);
        this.d.elements.forEach((el, i) => {
          if (el.x >= x0 && el.x <= x1 && el.y >= y0 && el.y <= y1) hits.add(i);
        });
        this.sel = hits;
      }
      this.renderAll();
    }

    onDbl(e) {
      const idx = this.hit(e);
      if (idx === null) return;
      const el = this.d.elements[idx];
      if (el.type !== 'text' && el.type !== 'player') return;
      const v = window.prompt(el.type === 'text' ? 'Text:' : 'Nummer / Text:', el.label || '');
      if (v === null) return;
      this.pushUndo(JSON.stringify(this.d.elements));
      el.label = v.trim();
      this.emit();
      this.renderAll();
    }

    key(e) {
      if (!this.host.isConnected) return;
      const tag = document.activeElement && document.activeElement.tagName;
      if (tag === 'INPUT' || tag === 'TEXTAREA' || tag === 'SELECT') return;
      const mod = e.ctrlKey || e.metaKey;
      const k = e.key.toLowerCase();
      if ((e.key === 'Delete' || e.key === 'Backspace') && this.sel.size) {
        e.preventDefault();
        this.deleteSel();
      } else if (e.key === 'Escape') {
        this.sel.clear();
        this.tool = 'select';
        this.renderAll();
      } else if (mod && k === 'z' && !e.shiftKey) {
        e.preventDefault();
        this.undo();
      } else if (mod && (k === 'y' || (k === 'z' && e.shiftKey))) {
        e.preventDefault();
        this.redo();
      } else if (mod && k === 'd') {
        e.preventDefault();
        this.duplicate();
      } else if (e.key.startsWith('Arrow') && this.sel.size) {
        e.preventDefault();
        const s = e.shiftKey ? SNAP : 0.0125;
        const [dx, dy] = { ArrowLeft: [-s, 0], ArrowRight: [s, 0], ArrowUp: [0, -s], ArrowDown: [0, s] }[e.key];
        this.pushUndo(JSON.stringify(this.d.elements));
        for (const i of this.sel) {
          const el = this.d.elements[i];
          if (!el || el.locked) continue;
          el.x += dx; el.y += dy;
          if (el.x2 != null) { el.x2 += dx; el.y2 += dy; }
        }
        this.emit();
        this.renderAll();
      }
    }

    selList() { return [...this.sel].filter((i) => this.d.elements[i]).sort((a, b) => a - b); }

    deleteSel() {
      if (!this.sel.size) return;
      this.pushUndo(JSON.stringify(this.d.elements));
      this.d.elements = this.d.elements.filter((_, i) => !this.sel.has(i));
      this.sel.clear();
      this.emit();
      this.renderAll();
    }

    duplicate() {
      const list = this.selList();
      if (!list.length) return;
      this.pushUndo(JSON.stringify(this.d.elements));
      const add = [];
      for (const i of list) {
        const el = clone(this.d.elements[i]);
        el.x = el.x + 0.03; el.y = el.y + 0.03;
        if (el.x2 != null) { el.x2 += 0.03; el.y2 += 0.03; }
        delete el.groupId;
        add.push(el);
      }
      const start = this.d.elements.length;
      this.d.elements.push(...add);
      this.sel = new Set(add.map((_, k) => start + k));
      this.emit();
      this.renderAll();
    }

    zorder(front) {
      const list = this.selList();
      if (list.length !== 1) return;
      this.pushUndo(JSON.stringify(this.d.elements));
      const i = list[0];
      const [el] = this.d.elements.splice(i, 1);
      if (front) this.d.elements.push(el); else this.d.elements.unshift(el);
      this.sel = new Set([front ? this.d.elements.length - 1 : 0]);
      this.emit();
      this.renderAll();
    }

    applyProp(key, t) {
      const list = this.selList();
      const DEF = { size: 1, rotation: 0, opacity: 1, curve: 0, strokeWidth: 4, fillOpacity: 0.25, lineType: 'solid', lineStart: 'none', lineEnd: 'arrow', shape: 'rect', locked: false, label: '' };
      let v;
      if (t.type === 'checkbox') v = t.checked;
      else if (t.type === 'range' || t.type === 'number') v = parseFloat(t.value);
      else v = t.value;
      for (const i of list) {
        const el = this.d.elements[i];
        if (key === 'label' && !['player', 'text'].includes(el.type)) continue;
        if (['size', 'rotation'].includes(key) && ['arrow', 'zone'].includes(el.type)) continue;
        if (['lineType', 'lineStart', 'lineEnd', 'curve', 'strokeWidth'].includes(key) && el.type !== 'arrow') continue;
        if (['shape', 'fill', 'fillOpacity'].includes(key) && el.type !== 'zone') continue;
        if (DEF[key] !== undefined && v === DEF[key]) delete el[key];
        else el[key] = v;
        if (key === 'color' && el.type === 'zone') el.color = v;
      }
    }

    onInspInput(e) {
      const k = e.target.dataset.p;
      if (!k) return;
      if (!this.live) this.live = JSON.stringify(this.d.elements);
      this.applyProp(k, e.target);
      this.renderSvg();
    }

    onInspChange(e) {
      const k = e.target.dataset.p;
      if (!k) return;
      if (!this.live) this.live = JSON.stringify(this.d.elements);
      this.applyProp(k, e.target);
      this.pushUndo(this.live);
      this.live = null;
      this.emit();
      this.renderAll();
    }

    renderAll() {
      this.renderSvg();
      this.renderInsp();
      this.host.querySelector('[data-field]').value = this.d.field;
      this.host.querySelectorAll('[data-tool]').forEach((b) => b.classList.toggle('on', b.dataset.tool === this.tool));
      this.host.querySelector('[data-act="undo"]').disabled = !this.undoStack.length;
      this.host.querySelector('[data-act="redo"]').disabled = !this.redoStack.length;
    }

    renderSvg() {
      const g = PITCH.get(this.d.field);
      const H = this.H();
      let inner = pitchSvg(g, H);
      inner += this.d.elements.map((el, i) => elSvg(el, i, H, this.sel.has(i))).join('');
      const dr = this.drag;
      if (dr && dr.mode === 'marquee') {
        const x0 = Math.min(dr.start.x, dr.cur.x) * W, x1 = Math.max(dr.start.x, dr.cur.x) * W;
        const y0 = Math.min(dr.start.y, dr.cur.y) * H, y1 = Math.max(dr.start.y, dr.cur.y) * H;
        inner += `<rect x="${f(x0)}" y="${f(y0)}" width="${f(x1 - x0)}" height="${f(y1 - y0)}" fill="#FFFFFF" fill-opacity=".08" stroke="#FFFFFF" stroke-dasharray="6 4" pointer-events="none"/>`;
      }
      this.svg.setAttribute('viewBox', `${-MARGIN} ${-MARGIN} ${W + 2 * MARGIN} ${H + 2 * MARGIN}`);
      this.svg.innerHTML = inner;
    }

    renderInsp() {
      const list = this.selList();
      if (!list.length) {
        this.insp.innerHTML = '<p class="hint">Nichts ausgewählt. Mit „Auswahl“ ein Element antippen oder einen Rahmen ziehen.</p>';
        return;
      }
      const multi = list.length > 1;
      const el = this.d.elements[list[0]];
      const head = `<div class="ins-h"><span>${multi ? list.length + ' Elemente' : TYPE_LABEL[el.type]}</span>
        <label class="row"><input type="checkbox" data-p="locked" ${el.locked ? 'checked' : ''}> gesperrt</label></div>`;
      const colorVal = (c) => (/^#[0-9a-f]{6}$/i.test(c || '') ? c : '#ffffff');
      const range = (k, label, min, max, step, val) =>
        `<label>${label} <span class="muted small">${f(val)}</span><input type="range" data-p="${k}" min="${min}" max="${max}" step="${step}" value="${val}"></label>`;
      let props = '';
      if (!multi) {
        const isPoint = ['player', 'cone', 'goal', 'ball', 'text'].includes(el.type);
        props += `<label>Farbe<input type="color" data-p="color" value="${colorVal(el.color || DEFAULT_COLOR[el.type])}"></label>`;
        if (el.type === 'player' || el.type === 'text') {
          props += `<label>${el.type === 'player' ? 'Nummer / Text' : 'Text'}<input data-p="label" value="${esc(el.label || '')}"></label>`;
        }
        if (isPoint) {
          props += range('size', 'Größe', 0.4, 2.5, 0.05, el.size || 1);
          if (el.type !== 'text') props += range('rotation', 'Drehung', -180, 180, 5, el.rotation || 0);
        }
        props += range('opacity', 'Deckkraft', 0.1, 1, 0.05, el.opacity == null ? 1 : el.opacity);
        if (el.type === 'arrow') {
          props += `<label>Linie<select data-p="lineType">${['solid', 'dashed', 'wavy', 'double'].map((v) => `<option value="${v}" ${(el.lineType || 'solid') === v ? 'selected' : ''}>${{ solid: 'Durchgezogen', dashed: 'Gestrichelt', wavy: 'Wellig', double: 'Doppelt' }[v]}</option>`).join('')}</select></label>`;
          props += `<label>Anfang<select data-p="lineStart"><option value="none" ${(el.lineStart || 'none') === 'none' ? 'selected' : ''}>ohne Spitze</option><option value="arrow" ${el.lineStart === 'arrow' ? 'selected' : ''}>Spitze</option></select></label>`;
          props += `<label>Ende<select data-p="lineEnd"><option value="none" ${el.lineEnd === 'none' ? 'selected' : ''}>ohne Spitze</option><option value="arrow" ${(el.lineEnd || 'arrow') === 'arrow' ? 'selected' : ''}>Spitze</option></select></label>`;
          props += range('curve', 'Bogen', -0.5, 0.5, 0.05, el.curve || 0);
          props += range('strokeWidth', 'Strichstärke', 1, 12, 0.5, el.strokeWidth || 4);
        }
        if (el.type === 'zone') {
          props += `<label>Form<select data-p="shape"><option value="rect" ${(el.shape || 'rect') === 'rect' ? 'selected' : ''}>Rechteck</option><option value="ellipse" ${el.shape === 'ellipse' ? 'selected' : ''}>Ellipse</option></select></label>`;
          props += `<label>Füllfarbe<input type="color" data-p="fill" value="${colorVal(el.fill || DEFAULT_COLOR.zone)}"></label>`;
          props += range('fillOpacity', 'Füll-Deckkraft', 0, 1, 0.05, el.fillOpacity == null ? 0.25 : el.fillOpacity);
        }
      }
      const acts = `<div class="acts">
        <button type="button" class="btn small" data-act="dup">Duplizieren</button>
        ${multi ? '' : '<button type="button" class="btn small" data-act="front">Nach vorn</button><button type="button" class="btn small" data-act="back">Nach hinten</button>'}
        <button type="button" class="btn small danger" data-act="del">Löschen</button></div>`;
      this.insp.innerHTML = head + `<div class="grid2" style="display:contents">${props}</div>` + acts;
    }
  }

  // ───────────────────────── Zustand & Cloud ─────────────────────────
  const T = CC.token;
  const S = {
    name: '', team: '',
    exercises: [], sessions: [], items: [],
    tab: 'lib',
    filt: { q: '', cat: '', fav: false, arch: false, sesArch: false },
    view: null,        // { kind: 'list' } | { kind: 'ex', ex } | { kind: 'ses', ses, items }
    sketch: null,
    timer: null,
    pending: null,     // Funktion, die beim Autospeichern läuft
    busy: false,
  };

  const $main = () => $('#main');
  function toast(msg, isErr) {
    const t = $('#toast');
    t.textContent = msg;
    t.className = 'toast' + (isErr ? ' err' : '');
    t.hidden = false;
    clearTimeout(toast._t);
    toast._t = setTimeout(() => { t.hidden = true; }, 3200);
  }
  function setStatus(msg, isErr) {
    const s = $('#status');
    s.textContent = msg || '';
    s.className = 'status' + (isErr ? ' err' : '');
  }

  async function call(fn, body) {
    try {
      return await CC.rpc(fn, { p_token: T, ...body });
    } catch (err) {
      // HTTP 400 = Datenbank hat die Änderung abgelehnt (z. B. fehlende Übung in der Einheit).
      const msg = String((err && err.message) || err);
      return { ok: false, error: /HTTP 400/.test(msg) ? 'bad_request' : 'net' };
    }
  }

  function exFromRow(r) {
    return {
      id: r.id, title: r.title || '',
      categories: parse(r.categories, []),
      aufbau: r.aufbau || '', ablauf: r.ablauf || '',
      coaching_points: r.coaching_points || '', varianten: r.varianten || '',
      min_players: r.min_players ?? null,
      needs_goalkeeper: r.needs_goalkeeper === 1 || r.needs_goalkeeper === true,
      goalkeepers: r.goalkeepers ?? null,
      duration_min: r.duration_min ?? null,
      material: r.material || '',
      diagram: parse(r.diagram, null),
      video_links: parse(r.video_links, []),
      sketch_photo: r.sketch_photo || null,
      created_by: r.created_by || '',
      favorite: r.favorite === 1 || r.favorite === true,
      archived: r.archived === 1 || r.archived === true,
    };
  }
  function sesFromRow(r) {
    return {
      id: r.id, date: r.date || '',
      field_players: r.field_players ?? 0,
      goalkeepers: r.goalkeepers ?? 0,
      categories: parse(r.categories, []),
      note: r.note || '',
      archived: r.archived === 1 || r.archived === true,
      created_by: r.created_by || '',
    };
  }
  function itemFromRow(r) {
    return { id: r.id, session_id: r.session_id, exercise_id: r.exercise_id, order_index: r.order_index ?? 0, duration_min: r.duration_min ?? null, note: r.note || '' };
  }
  function exPayload(ex) {
    return {
      id: ex.id, title: ex.title, categories: ex.categories,
      aufbau: ex.aufbau, ablauf: ex.ablauf, coaching_points: ex.coaching_points, varianten: ex.varianten,
      min_players: ex.min_players, needs_goalkeeper: ex.needs_goalkeeper ? 1 : 0,
      goalkeepers: ex.goalkeepers, duration_min: ex.duration_min, material: ex.material,
      diagram: ex.diagram, video_links: ex.video_links, sketch_photo: ex.sketch_photo,
      favorite: ex.favorite ? 1 : 0, archived: ex.archived ? 1 : 0,
    };
  }
  function sesPayload(s) {
    return { id: s.id, date: s.date, field_players: s.field_players, goalkeepers: s.goalkeepers, categories: s.categories, note: s.note, archived: s.archived ? 1 : 0 };
  }
  const errText = (r) => ERR[r.error]
    || (r.error === 'net' ? 'Keine Verbindung. Änderung nicht gespeichert.'
    : r.error === 'bad_request' ? 'Die Datenbank hat die Änderung abgelehnt. Bitte Eingaben prüfen.'
    : 'Speichern fehlgeschlagen.');

  async function loadState() {
    const r = await call('training_web_state', {});
    if (!r || !r.ok) throw new Error(ERR.invalid);
    S.name = r.name || '';
    S.team = r.team || '';
    S.exercises = (r.exercises || []).map(exFromRow);
    S.sessions = (r.sessions || []).map(sesFromRow);
    S.items = (r.items || []).map(itemFromRow);
    $('#who').textContent = [S.name, S.team].filter(Boolean).join(' · ');
  }

  async function saveExercise(ex) {
    const r = await call('training_web_save_exercise', { p: exPayload(ex) });
    if (!r.ok) throw new Error(errText(r));
    const i = S.exercises.findIndex((x) => x.id === ex.id);
    const copy = clone(ex);
    if (!copy.created_by) copy.created_by = S.name;
    if (i >= 0) S.exercises[i] = copy; else S.exercises.push(copy);
    return copy;
  }

  async function deleteExercise(id) {
    const r = await call('training_web_delete_exercise', { p_id: id });
    if (!r.ok) throw new Error(errText(r));
    S.exercises = S.exercises.filter((x) => x.id !== id);
  }

  async function saveSession(s, items) {
    const body = {
      p: sesPayload(s),
      p_items: items.map((it, i) => ({ id: it.id, exercise_id: it.exercise_id, order_index: i, duration_min: it.duration_min, note: it.note || '' })),
    };
    const r = await call('training_web_save_session', body);
    if (!r.ok) throw new Error(errText(r));
    const i = S.sessions.findIndex((x) => x.id === s.id);
    const copy = clone(s);
    if (!copy.created_by) copy.created_by = S.name;
    if (i >= 0) S.sessions[i] = copy; else S.sessions.push(copy);
    S.items = S.items.filter((x) => x.session_id !== s.id);
    S.items.push(...items.map((it, k) => ({ ...it, session_id: s.id, order_index: k })));
    return copy;
  }

  async function deleteSession(id) {
    const r = await call('training_web_delete_session', { p_id: id });
    if (!r.ok) throw new Error(errText(r));
    S.sessions = S.sessions.filter((x) => x.id !== id);
    S.items = S.items.filter((x) => x.session_id !== id);
  }

  // Autospeichern: nach 1,5 s Pause; Status zeigt den Zustand.
  function scheduleSave(fn) {
    S.pending = fn;
    setStatus('Ungespeichert …');
    clearTimeout(S.timer);
    S.timer = setTimeout(runPending, 1500);
  }
  async function runPending() {
    clearTimeout(S.timer);
    const fn = S.pending;
    if (!fn) return;
    S.pending = null;
    setStatus('Speichert …');
    try {
      await fn();
      setStatus('Gespeichert · ' + new Date().toLocaleTimeString('de-DE', { hour: '2-digit', minute: '2-digit' }));
    } catch (err) {
      setStatus(err.message, true);
      toast(err.message, true);
    }
  }
  async function flush() { if (S.pending) await runPending(); }

  // ───────────────────────── Hilfen für Anzeige ─────────────────────────
  const allCats = () => {
    const set = new Set(PRESET_CATS);
    S.exercises.forEach((e) => e.categories.forEach((c) => set.add(c)));
    S.sessions.forEach((s) => s.categories.forEach((c) => set.add(c)));
    return [...set].sort((a, b) => a.localeCompare(b, 'de'));
  };
  const fmtDate = (d) => {
    const dt = new Date(d);
    return isNaN(dt) ? '' : dt.toLocaleString('de-DE', { weekday: 'short', day: '2-digit', month: '2-digit', year: 'numeric', hour: '2-digit', minute: '2-digit' });
  };
  const sumMin = (items) => items.reduce((a, it) => a + (it.duration_min || 0), 0);
  const exById = (id) => S.exercises.find((e) => e.id === id);
  const itemsOf = (sid) => S.items.filter((i) => i.session_id === sid).sort((a, b) => a.order_index - b.order_index);
  const chipRow = (list, sel, attr) => list.map((c) => `<button type="button" class="chip ${sel.includes(c) ? 'on' : ''}" data-${attr}="${esc(c)}">${esc(c)}</button>`).join('');

  // ───────────────────────── Ansichten: Übungen ─────────────────────────
  function renderLib() {
    S.view = { kind: 'list' };
    const cats = [...new Set(S.exercises.flatMap((e) => e.categories))].sort((a, b) => a.localeCompare(b, 'de'));
    const q = S.filt.q.trim().toLowerCase();
    const list = S.exercises
      .filter((e) => (S.filt.arch || !e.archived))
      .filter((e) => !S.filt.fav || e.favorite)
      .filter((e) => !S.filt.cat || e.categories.includes(S.filt.cat))
      .filter((e) => !q || [e.title, e.aufbau, e.ablauf, e.coaching_points, e.categories.join(' ')].join(' ').toLowerCase().includes(q))
      .sort((a, b) => Number(b.favorite) - Number(a.favorite) || a.title.localeCompare(b.title, 'de'));
    $main().innerHTML = `
      <div class="head-row"><h2>Übungs-Bibliothek</h2><button type="button" class="btn pri" id="newEx">+ Neue Übung</button></div>
      <div class="tbar">
        <input id="q" placeholder="Suchen (Titel, Ablauf, Trainingsart …)" value="${esc(S.filt.q)}">
        <select id="cat" style="width:auto;flex:0 1 auto"><option value="">alle Trainingsarten</option>${cats.map((c) => `<option ${S.filt.cat === c ? 'selected' : ''}>${esc(c)}</option>`).join('')}</select>
        <label class="chk"><input type="checkbox" id="fav" ${S.filt.fav ? 'checked' : ''}> nur Favoriten</label>
        <label class="chk"><input type="checkbox" id="arch" ${S.filt.arch ? 'checked' : ''}> Archiv zeigen</label>
      </div>
      ${list.length ? list.map(exCard).join('') : '<div class="card msg"><p class="muted">Noch keine Übungen. Mit „Neue Übung“ anlegen.</p></div>'}`;
    $('#newEx').onclick = () => openEx(newEx(), true);
    $('#q').oninput = (e) => { S.filt.q = e.target.value; renderLibList(); };
    $('#cat').onchange = (e) => { S.filt.cat = e.target.value; renderLib(); };
    $('#fav').onchange = (e) => { S.filt.fav = e.target.checked; renderLib(); };
    $('#arch').onchange = (e) => { S.filt.arch = e.target.checked; renderLib(); };
    $main().onclick = onLibClick;
  }
  function renderLibList() {
    // Nur die Liste neu zeichnen, damit das Suchfeld den Fokus behält.
    const keep = $('#q');
    const pos = keep.selectionStart;
    renderLib();
    const q = $('#q');
    q.focus();
    q.setSelectionRange(pos, pos);
  }
  function exCard(e) {
    const meta = [
      e.min_players ? `ab ${e.min_players} Spieler` : null,
      e.goalkeepers ? `${e.goalkeepers} TW` : (e.needs_goalkeeper ? 'TW nötig' : null),
      e.duration_min ? `${e.duration_min} Min` : null,
      e.created_by ? `von ${e.created_by}` : null,
    ].filter(Boolean).join(' · ');
    return `<article class="card ex ${e.archived ? 'off' : ''}" data-ex="${esc(e.id)}">
      <div class="head-row" style="margin:0"><h3>${esc(e.title || 'Ohne Titel')}</h3>
        <button type="button" class="star ${e.favorite ? 'on' : ''}" data-fav="${esc(e.id)}" title="Favorit">★</button></div>
      <div class="meta">${esc(meta) || '&nbsp;'}</div>
      ${e.categories.length ? `<div class="chips">${e.categories.map((c) => `<span class="chip static">${esc(c)}</span>`).join('')}</div>` : ''}
      ${e.archived ? '<div class="meta">archiviert</div>' : ''}
    </article>`;
  }
  async function onLibClick(ev) {
    const star = ev.target.closest('[data-fav]');
    if (star) {
      ev.stopPropagation();
      const ex = exById(star.dataset.fav);
      if (!ex) return;
      const copy = { ...clone(ex), favorite: !ex.favorite };
      try { await saveExercise(copy); renderLib(); } catch (err) { toast(err.message, true); }
      return;
    }
    const card = ev.target.closest('[data-ex]');
    if (card) {
      const ex = exById(card.dataset.ex);
      if (ex) openEx(clone(ex));
    }
  }

  function newEx() {
    return {
      id: uid(), title: '', categories: [], aufbau: '', ablauf: '', coaching_points: '', varianten: '',
      min_players: null, needs_goalkeeper: false, goalkeepers: null, duration_min: null, material: '',
      diagram: { field: 'full', elements: [] }, video_links: [], sketch_photo: null,
      created_by: S.name, favorite: false, archived: false,
    };
  }

  // ───────────────────────── Übung bearbeiten ─────────────────────────
  function openEx(ex, isNew = false) {
    closeSketch();
    S.view = { kind: 'ex', ex, isNew };
    const dirtyCats = () => allCats();
    $main().innerHTML = `
      <div class="head-row"><button type="button" class="btn ghost small" id="back">← Zurück</button>
        <span class="muted small">${isNew ? 'Neue Übung' : 'Übung bearbeiten'}</span></div>
      <div class="stack">
        <label>Titel<input id="f-title" value="${esc(ex.title)}" placeholder="z. B. 4 gegen 2 im Drittel"></label>
        <div><div class="sec">Trainingsarten</div>
          <div class="chips" id="cats">${chipRow(dirtyCats(), ex.categories, 'cat')}</div>
          <div class="row-btns" style="margin-top:8px"><input id="cat-new" placeholder="neue Trainingsart + Enter" style="flex:1 1 200px"></div>
        </div>
        <div class="grid3">
          <label>Spieler (ab)<input type="number" min="0" id="f-min" value="${ex.min_players ?? ''}"></label>
          <label>Torhüter<input type="number" min="0" id="f-gk" value="${ex.goalkeepers ?? ''}"></label>
          <label>Dauer (Min)<input type="number" min="0" id="f-dur" value="${ex.duration_min ?? ''}"></label>
        </div>
        <label class="row"><input type="checkbox" id="f-needgk" ${ex.needs_goalkeeper ? 'checked' : ''}> Torhüter nötig</label>
        <label>Aufbau<textarea id="f-aufbau">${esc(ex.aufbau)}</textarea></label>
        <label>Ablauf<textarea id="f-ablauf">${esc(ex.ablauf)}</textarea></label>
        <label>Coaching-Punkte<textarea id="f-coach">${esc(ex.coaching_points)}</textarea></label>
        <label>Varianten<textarea id="f-var">${esc(ex.varianten)}</textarea></label>
        <label>Material<input id="f-mat" value="${esc(ex.material)}"></label>
        <label>Video-Links (einer pro Zeile)<textarea id="f-video">${esc((ex.video_links || []).join('\n'))}</textarea></label>
        <div><div class="sec">Skizze</div><div id="sketch"></div></div>
      </div>
      <div class="row-btns" style="margin:14px 0">
        <button type="button" class="btn pri" id="save">Speichern</button>
        <button type="button" class="btn" id="fav">${ex.favorite ? '★ Favorit' : '☆ Favorit'}</button>
        <button type="button" class="btn" id="arch">${ex.archived ? 'Wiederherstellen' : 'Archivieren'}</button>
        ${isNew ? '' : '<button type="button" class="btn danger" id="del">Löschen</button>'}
      </div>`;
    const w = (fn) => (ev) => { fn(ev); markEx(); };
    const bindText = (id, key, num = false) => {
      $('#' + id).oninput = w((e) => {
        const v = e.target.value;
        ex[key] = num ? (v === '' ? null : Number(v)) : v;
      });
    };
    bindText('f-title', 'title');
    bindText('f-min', 'min_players', true);
    bindText('f-gk', 'goalkeepers', true);
    bindText('f-dur', 'duration_min', true);
    bindText('f-aufbau', 'aufbau');
    bindText('f-ablauf', 'ablauf');
    bindText('f-coach', 'coaching_points');
    bindText('f-var', 'varianten');
    bindText('f-mat', 'material');
    $('#f-needgk').onchange = w((e) => { ex.needs_goalkeeper = e.target.checked; });
    $('#f-video').oninput = w((e) => { ex.video_links = e.target.value.split('\n').map((s) => s.trim()).filter(Boolean); });
    $('#cats').onclick = w((e) => {
      const b = e.target.closest('[data-cat]');
      if (!b) return;
      const c = b.dataset.cat;
      ex.categories = ex.categories.includes(c) ? ex.categories.filter((x) => x !== c) : [...ex.categories, c];
      b.classList.toggle('on', ex.categories.includes(c));
    });
    $('#cat-new').onkeydown = (e) => {
      if (e.key !== 'Enter') return;
      e.preventDefault();
      const v = e.target.value.trim();
      if (!v) return;
      if (!ex.categories.includes(v)) ex.categories.push(v);
      e.target.value = '';
      $('#cats').innerHTML = chipRow(allCats(), ex.categories, 'cat');
      markEx();
    };
    $('#back').onclick = async () => { await flush(); renderTab(); };
    $('#save').onclick = async () => {
      if (!ex.title.trim()) { toast('Bitte einen Titel eingeben.', true); return; }
      await saveNow(async () => { await saveExercise(ex); });
      S.view.isNew = false;
    };
    $('#fav').onclick = w(() => { ex.favorite = !ex.favorite; $('#fav').textContent = ex.favorite ? '★ Favorit' : '☆ Favorit'; });
    $('#arch').onclick = w(() => { ex.archived = !ex.archived; $('#arch').textContent = ex.archived ? 'Wiederherstellen' : 'Archivieren'; });
    const del = $('#del');
    if (del) del.onclick = async () => {
      if (!confirm('Übung wirklich löschen? Das geht nur, wenn sie in keiner Einheit steckt.')) return;
      try { await deleteExercise(ex.id); toast('Übung gelöscht.'); S.view = null; renderTab(); } catch (err) { toast(err.message, true); }
    };
    // Skizze
    const diag = ex.diagram && typeof ex.diagram === 'object' ? ex.diagram : { field: 'full', elements: [] };
    S.sketch = new Sketch($('#sketch'), diag, (nd) => { ex.diagram = nd; markEx(); });
    S.sketchOwner = ex.id;
  }

  function markEx() {
    const ex = S.view && S.view.ex;
    if (!ex) return;
    // Neue Übung ohne Titel nicht automatisch anlegen (sonst leere Karten).
    if (S.view.isNew && !ex.title.trim()) { setStatus('Titel eingeben, dann wird gespeichert.'); return; }
    scheduleSave(async () => { await saveExercise(ex); });
  }

  // Speichern ohne Autospeicher-Wartezeit (Button).
  async function saveNow(fn) {
    clearTimeout(S.timer);
    S.pending = null;
    setStatus('Speichert …');
    try {
      await fn();
      setStatus('Gespeichert · ' + new Date().toLocaleTimeString('de-DE', { hour: '2-digit', minute: '2-digit' }));
      toast('Gespeichert.');
    } catch (err) {
      setStatus(err.message, true);
      toast(err.message, true);
    }
  }

  function closeSketch() {
    if (S.sketch) S.sketch.destroy();
    S.sketch = null;
  }

  // ───────────────────────── Ansichten: Einheiten ─────────────────────────
  function renderSes() {
    closeSketch();
    S.view = { kind: 'list' };
    const list = S.sessions
      .filter((s) => S.filt.sesArch || !s.archived)
      .sort((a, b) => (b.date || '').localeCompare(a.date || ''));
    $main().innerHTML = `
      <div class="head-row"><h2>Einheiten</h2><button type="button" class="btn pri" id="newSes">+ Neue Einheit</button></div>
      <div class="tbar"><label class="chk"><input type="checkbox" id="sarch" ${S.filt.sesArch ? 'checked' : ''}> Archiv zeigen</label></div>
      ${list.length ? list.map(sesCard).join('') : '<div class="card msg"><p class="muted">Noch keine Einheiten. Mit „Neue Einheit“ anlegen.</p></div>'}`;
    $('#newSes').onclick = () => openSes(newSes());
    $('#sarch').onchange = (e) => { S.filt.sesArch = e.target.checked; renderSes(); };
    $main().onclick = (ev) => {
      const c = ev.target.closest('[data-ses]');
      if (!c) return;
      const s = S.sessions.find((x) => x.id === c.dataset.ses);
      if (s) openSes(clone(s));
    };
  }
  function sesCard(s) {
    const items = itemsOf(s.id);
    return `<article class="card ses ${s.archived ? 'off' : ''}" data-ses="${esc(s.id)}">
      <h3>${esc(fmtDate(s.date) || 'Ohne Datum')}</h3>
      <div class="meta">${s.field_players} Feldspieler · ${s.goalkeepers} TW · ${items.length} Übungen · ${sumMin(items)} Min${s.created_by ? ' · von ' + esc(s.created_by) : ''}${s.archived ? ' · archiviert' : ''}</div>
      ${s.categories.length ? `<div class="chips">${s.categories.map((c) => `<span class="chip static">${esc(c)}</span>`).join('')}</div>` : ''}
      ${s.note ? `<div class="meta" style="margin-top:6px">${esc(s.note)}</div>` : ''}
    </article>`;
  }
  function newSes() {
    const d = new Date();
    d.setMinutes(0, 0, 0);
    d.setHours(d.getHours() + 1);
    const pad = (n) => String(n).padStart(2, '0');
    const local = `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}T${pad(d.getHours())}:${pad(d.getMinutes())}`;
    return { id: uid(), date: local + ':00.000', field_players: 12, goalkeepers: 2, categories: [], note: '', archived: false, created_by: S.name };
  }

  // ───────────────────────── Einheit bearbeiten ─────────────────────────
  function openSes(s) {
    closeSketch();
    const items = itemsOf(s.id).map((it) => ({ ...it }));
    S.view = { kind: 'ses', ses: s, items };
    const local = (s.date || '').slice(0, 16);
    $main().innerHTML = `
      <div class="head-row"><button type="button" class="btn ghost small" id="back">← Zurück</button>
        <span class="muted small">${S.sessions.some((x) => x.id === s.id) ? 'Einheit bearbeiten' : 'Neue Einheit'}${s.created_by ? ' · angelegt von ' + esc(s.created_by) : ''}</span></div>
      <div class="stack">
        <div class="grid3">
          <label style="grid-column:1/-1">Datum & Uhrzeit<input type="datetime-local" id="s-date" value="${esc(local)}"></label>
          <label>Feldspieler<input type="number" min="0" id="s-field" value="${s.field_players}"></label>
          <label>Torhüter<input type="number" min="0" id="s-gk" value="${s.goalkeepers}"></label>
        </div>
        <div><div class="sec">Trainingsarten</div>
          <div class="chips" id="s-cats">${chipRow(allCats(), s.categories, 'scat')}</div></div>
        <label>Notiz<textarea id="s-note">${esc(s.note)}</textarea></label>
        <div><div class="sec">Ablauf</div>
          <div class="items" id="s-items"></div>
          <div class="total" id="s-total"></div>
        </div>
        <div><div class="sec">Übung hinzufügen</div>
          <div class="tbar" style="margin:0"><input id="s-search" placeholder="Übung suchen …">
            <label class="chk"><input type="checkbox" id="s-fit" checked> nur passende</label></div>
          <div class="pick" id="s-pick"></div></div>
      </div>
      <div class="row-btns" style="margin:14px 0">
        <button type="button" class="btn pri" id="save">Speichern</button>
        <button type="button" class="btn" id="arch">${s.archived ? 'Wiederherstellen' : 'Archivieren'}</button>
        ${S.sessions.some((x) => x.id === s.id) ? '<button type="button" class="btn danger" id="del">Löschen</button>' : ''}
      </div>`;
    const mark = () => scheduleSave(async () => { await saveSession(s, S.view.items); });
    const redraw = () => { renderItems(); renderPick(); };

    $('#s-date').oninput = (e) => { if (e.target.value) s.date = e.target.value + ':00.000'; mark(); };
    $('#s-field').oninput = (e) => { s.field_players = Number(e.target.value) || 0; mark(); renderPick(); renderItems(); };
    $('#s-gk').oninput = (e) => { s.goalkeepers = Number(e.target.value) || 0; mark(); renderItems(); };
    $('#s-note').oninput = (e) => { s.note = e.target.value; mark(); };
    $('#s-cats').onclick = (e) => {
      const b = e.target.closest('[data-scat]');
      if (!b) return;
      const c = b.dataset.scat;
      s.categories = s.categories.includes(c) ? s.categories.filter((x) => x !== c) : [...s.categories, c];
      b.classList.toggle('on', s.categories.includes(c));
      mark();
    };
    $('#s-search').oninput = () => renderPick();
    $('#s-fit').onchange = () => renderPick();

    $('#s-items').onclick = (e) => {
      const b = e.target.closest('[data-do]');
      if (!b) return;
      const i = +b.dataset.idx;
      const list = S.view.items;
      if (b.dataset.do === 'up' && i > 0) [list[i - 1], list[i]] = [list[i], list[i - 1]];
      if (b.dataset.do === 'down' && i < list.length - 1) [list[i + 1], list[i]] = [list[i], list[i + 1]];
      if (b.dataset.do === 'del') list.splice(i, 1);
      redraw();
      mark();
    };
    $('#s-items').oninput = (e) => {
      const i = +e.target.dataset.idx;
      const it = S.view.items[i];
      if (!it) return;
      if (e.target.dataset.f === 'dur') it.duration_min = e.target.value === '' ? null : Number(e.target.value);
      if (e.target.dataset.f === 'note') it.note = e.target.value;
      $('#s-total').textContent = 'Gesamt: ' + sumMin(S.view.items) + ' Min';
      mark();
    };
    $('#s-pick').onclick = (e) => {
      const b = e.target.closest('[data-add]');
      if (!b) return;
      const ex = exById(b.dataset.add);
      if (!ex) return;
      S.view.items.push({ id: uid(), session_id: s.id, exercise_id: ex.id, order_index: S.view.items.length, duration_min: ex.duration_min ?? null, note: '' });
      redraw();
      mark();
    };

    function renderItems() {
      const list = S.view.items;
      $('#s-items').innerHTML = list.length
        ? list.map((it, i) => {
          const ex = exById(it.exercise_id);
          const fit = ex ? fitHint(ex, s) : { ok: false, text: 'Übung fehlt' };
          return `<div class="item">
            <div class="top"><span class="num">${i + 1}</span><span class="title">${esc(ex ? ex.title : 'Übung fehlt')}</span>
              <button type="button" class="btn small" data-do="up" data-idx="${i}" title="nach oben">↑</button>
              <button type="button" class="btn small" data-do="down" data-idx="${i}" title="nach unten">↓</button>
              <button type="button" class="btn small danger" data-do="del" data-idx="${i}" title="entfernen">✕</button></div>
            <div class="small ${fit.ok ? 'fit-ok' : 'fit-bad'}">${esc(fit.text)}</div>
            <div class="fields"><label>Minuten<input type="number" min="0" data-f="dur" data-idx="${i}" value="${it.duration_min ?? ''}"></label>
              <label>Notiz zur Übung<input data-f="note" data-idx="${i}" value="${esc(it.note || '')}"></label></div>
          </div>`;
        }).join('')
        : '<p class="muted">Noch keine Übungen in der Einheit.</p>';
      $('#s-total').textContent = 'Gesamt: ' + sumMin(list) + ' Min';
    }
    function renderPick() {
      const q = ($('#s-search').value || '').trim().toLowerCase();
      const fitOnly = $('#s-fit').checked;
      const used = new Set(S.view.items.map((i) => i.exercise_id));
      const list = S.exercises
        .filter((e) => !e.archived)
        .filter((e) => !q || [e.title, e.categories.join(' ')].join(' ').toLowerCase().includes(q))
        .filter((e) => !fitOnly || fitHint(e, s).ok || e.min_players == null)
        .sort((a, b) => Number(used.has(a.id)) - Number(used.has(b.id)) || a.title.localeCompare(b.title, 'de'))
        .slice(0, 60);
      $('#s-pick').innerHTML = list.length
        ? list.map((e) => {
          const fit = fitHint(e, s);
          return `<button type="button" data-add="${esc(e.id)}"><b>${esc(e.title || 'Ohne Titel')}</b>
            <small class="${fit.ok ? 'fit-ok' : 'fit-bad'}">${esc(fit.text)}${e.duration_min ? ' · ' + e.duration_min + ' Min' : ''}${used.has(e.id) ? ' · schon drin' : ''}</small></button>`;
        }).join('')
        : '<p class="muted small">Keine passende Übung. „nur passende“ abschalten oder Bibliothek erweitern.</p>';
    }

    renderItems();
    renderPick();

    $('#back').onclick = async () => { await flush(); renderTab(); };
    $('#save').onclick = async () => {
      if (!s.date) { toast('Bitte Datum eingeben.', true); return; }
      await saveNow(async () => { await saveSession(s, S.view.items); });
      S.view.ses = s;
    };
    $('#arch').onclick = () => { s.archived = !s.archived; $('#arch').textContent = s.archived ? 'Wiederherstellen' : 'Archivieren'; mark(); };
    const del = $('#del');
    if (del) del.onclick = async () => {
      if (!confirm('Einheit wirklich löschen?')) return;
      try { await deleteSession(s.id); toast('Einheit gelöscht.'); renderTab(); } catch (err) { toast(err.message, true); }
    };
  }

  function fitHint(ex, s) {
    const people = Number(s.field_players) || 0;
    const gk = Number(s.goalkeepers) || 0;
    const parts = [];
    let ok = true;
    if (ex.min_players && people < ex.min_players) { ok = false; parts.push(`braucht ${ex.min_players}+ Feldspieler`); }
    if (ex.needs_goalkeeper && gk < 1) { ok = false; parts.push('Torhüter nötig'); }
    return { ok, text: parts.length ? parts.join(' · ') : 'passt' };
  }

  // ───────────────────────── Navigation ─────────────────────────
  function renderTab() {
    closeSketch();
    document.querySelectorAll('#tabs [data-tab]').forEach((b) => b.classList.toggle('on', b.dataset.tab === S.tab));
    if (S.tab === 'lib') renderLib(); else renderSes();
  }

  async function boot() {
    if (!T) {
      $main().innerHTML = '<div class="card msg"><p>Kein Trainer-Link. Bitte den Link aus der App öffnen (Bewertungs-Links → Trainings-Link).</p></div>';
      return;
    }
    try {
      await loadState();
      renderTab();
    } catch (err) {
      $main().innerHTML = `<div class="card msg"><p>${esc(err.message)}</p></div>`;
    }
  }

  document.querySelectorAll('#tabs [data-tab]').forEach((b) => {
    b.addEventListener('click', async () => {
      await flush();
      S.tab = b.dataset.tab;
      renderTab();
    });
  });
  $('#reload').addEventListener('click', async () => {
    if (S.pending) { toast('Erst speichern …'); return; }
    try { await loadState(); renderTab(); toast('Neu geladen.'); } catch (err) { toast(err.message, true); }
  });
  window.addEventListener('beforeunload', (e) => { if (S.pending) { e.preventDefault(); e.returnValue = ''; } });

  boot();
})();
