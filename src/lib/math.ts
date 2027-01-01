/**
 * 요약과 답에 나오는 LaTeX 수식을 읽는다. Mac 앱의 MathText.swift와 같은 규칙이고, 그리는 일은 브라우저의 MathML에 맡긴다.
 * 모르는 명령은 이름을 그대로 보여 준다.
 */
export type Sort = 'ord' | 'op' | 'bin' | 'rel' | 'open' | 'close' | 'punct';
export type Node =
  | { t: 'sym'; s: string; k: Sort; face: Face } | { t: 'word'; s: string; k: Sort; num?: boolean } | { t: 'row'; of: Node[] } | { t: 'script'; on: Node; sub?: Node; sup?: Node }
  | { t: 'frac'; a: Node; b: Node; bar: boolean } | { t: 'root'; on: Node; n?: Node } | { t: 'fence'; l: string; on: Node; r: string } | { t: 'accent'; s: string; on: Node }
  | { t: 'line'; on: Node; under: boolean } | { t: 'stack'; on: Node; over?: Node; under?: Node } | { t: 'space'; em: number } | { t: 'grid'; rows: Node[][]; left: boolean };
export type Face = 'italic' | 'roman' | 'bold' | 'boldItalic' | 'script' | 'double' | 'fraktur';

const GREEK: Record<string, string> = { alpha: 'α', beta: 'β', gamma: 'γ', delta: 'δ', epsilon: 'ϵ', varepsilon: 'ε', zeta: 'ζ', eta: 'η', theta: 'θ', vartheta: 'ϑ', iota: 'ι', kappa: 'κ', lambda: 'λ', mu: 'μ', nu: 'ν', xi: 'ξ', pi: 'π', varpi: 'ϖ', rho: 'ρ', varrho: 'ϱ', sigma: 'σ', varsigma: 'ς', tau: 'τ', upsilon: 'υ', phi: 'ϕ', varphi: 'φ', chi: 'χ', psi: 'ψ', omega: 'ω', Gamma: 'Γ', Delta: 'Δ', Theta: 'Θ', Lambda: 'Λ', Xi: 'Ξ', Pi: 'Π', Sigma: 'Σ', Upsilon: 'Υ', Phi: 'Φ', Psi: 'Ψ', Omega: 'Ω' };
const MARKS: Record<Exclude<Sort, never>, Record<string, string>> = {
  ord: { infty: '∞', partial: '∂', nabla: '∇', forall: '∀', exists: '∃', neg: '¬', emptyset: '∅', varnothing: '∅', ell: 'ℓ', hbar: 'ℏ', Re: 'ℜ', Im: 'ℑ', top: '⊤', bot: '⊥', prime: '′', ldots: '…', dots: '…', cdots: '⋯', vdots: '⋮', ddots: '⋱', dagger: '†', checkmark: '✓', triangle: '△', square: '□', degree: '°', "%": '%', "#": '#', "&": '&', "_": '_', "$": '$', "|": '‖', Vert: '‖', vert: '|' },
  op: { sum: '∑', prod: '∏', int: '∫', iint: '∬', oint: '∮', bigcup: '⋃', bigcap: '⋂', bigoplus: '⨁', bigotimes: '⨂' },
  bin: { times: '×', cdot: '⋅', pm: '±', mp: '∓', div: '÷', ast: '∗', star: '⋆', circ: '∘', bullet: '∙', oplus: '⊕', otimes: '⊗', odot: '⊙', cup: '∪', cap: '∩', setminus: '∖', wedge: '∧', vee: '∨', land: '∧', lor: '∨' },
  rel: { leq: '≤', le: '≤', geq: '≥', ge: '≥', neq: '≠', ne: '≠', approx: '≈', sim: '∼', simeq: '≃', cong: '≅', equiv: '≡', propto: '∝', ll: '≪', gg: '≫', in: '∈', notin: '∉', ni: '∋', subset: '⊂', subseteq: '⊆', supset: '⊃', supseteq: '⊇', to: '→', rightarrow: '→', leftarrow: '←', gets: '←', leftrightarrow: '↔', Rightarrow: '⇒', Leftarrow: '⇐', Leftrightarrow: '⇔', iff: '⇔', implies: '⇒', longrightarrow: '⟶', mapsto: '↦', uparrow: '↑', downarrow: '↓', mid: '∣', parallel: '∥', perp: '⊥', coloneqq: '≔', triangleq: '≜', lesssim: '≲', gtrsim: '≳' },
  open: { langle: '⟨', lfloor: '⌊', lceil: '⌈', "{": '{', lbrace: '{', lVert: '‖', lvert: '|' },
  close: { rangle: '⟩', rfloor: '⌋', rceil: '⌉', "}": '}', rbrace: '}', rVert: '‖', rvert: '|' },
  punct: { colon: ':' },
};
const NAMES = new Set('log ln lg exp max min sup inf lim limsup liminf sin cos tan cot sinh cosh tanh arcsin arccos arctan det dim ker arg argmin argmax deg gcd Pr softmax sigmoid sign diag tr rank KL'.split(' '));
const FACES: Record<string, Face> = { mathrm: 'roman', mathit: 'italic', mathbf: 'bold', boldsymbol: 'boldItalic', bm: 'boldItalic', mathcal: 'script', mathscr: 'script', mathbb: 'double', mathfrak: 'fraktur', mathsf: 'roman', mathtt: 'roman', mathnormal: 'italic', rm: 'roman', bf: 'bold' };
const TEXTS = new Set('text textrm textit textbf textsf texttt mbox operatorname hbox'.split(' '));
const HATS: Record<string, string> = { hat: 'ˆ', widehat: 'ˆ', tilde: '˜', widetilde: '˜', vec: '→', dot: '˙', ddot: '¨', check: 'ˇ', breve: '˘' };
const GAPS: Record<string, number> = { ',': 0.17, ':': 0.22, ';': 0.28, '!': -0.17, ' ': 0.25, quad: 1, qquad: 2, thinspace: 0.17, enspace: 0.5 };
const SILENT = new Set('displaystyle textstyle scriptstyle limits nolimits big Big bigg Bigg bigl bigr Bigl Bigr biggl biggr Biggl Biggr bigm middle nonumber notag protect'.split(' '));
const FORMS = new Set('frac dfrac tfrac cfrac binom sqrt left begin bar overline underline overset underset stackrel underbrace overbrace not pmod bmod'.split(' '));
const mark = (n: string): [string, Sort] | null => { for (const k of Object.keys(MARKS) as Sort[]) if (Object.hasOwn(MARKS[k], n)) return [MARKS[k][n], k]; return null; };
const own = <T,>(o: Record<string, T>, k: string): T | undefined => (Object.hasOwn(o, k) ? o[k] : undefined);
/** 이 명령을 그릴 수 있는지 */
export const knows = (n: string) => !!(own(GREEK, n) || mark(n) || NAMES.has(n) || own(FACES, n) || TEXTS.has(n) || own(HATS, n) || FORMS.has(n));

const letter = (x?: string) => !!x && /^[A-Za-z]$/.test(x), digit = (x?: string) => !!x && /^[0-9]$/.test(x), GREEKS = new Set(Object.values(GREEK));
const word = (s: string, k: Sort = 'ord', num = false): Node => ({ t: 'word', s, k, ...(num ? { num } : {}) });

class Parser {
  i = 0; depth = 0;
  readonly c: string[];
  constructor(s: string) { this.c = [...s]; }
  get now(): string | undefined { return this.c[this.i]; }
  private at(s: string, k = this.i) { return this.c.slice(k, k + s.length).join('') === s; }
  private blank() { while (this.now === ' ') this.i++; }

  row(face: Face, stop: () => boolean = () => false): Node {
    const out: Node[] = [];
    this.depth++;
    while (this.i < this.c.length && !stop()) {
      // 너무 깊이 겹친 것은 더 읽지 않고 지나간다. 자리를 옮기지 않으면 끝나지 않는다.
      if (this.depth >= 40) { this.i++; continue; }
      const from = this.i;
      let n = this.atom(face, false), sub: Node | undefined, sup: Node | undefined;
      if (!n) { if (this.i === from) this.i++; continue; }
      const raise = (a: Node) => { sup = sup ? { t: 'row', of: [sup, a] } : a; };
      for (let x = this.now; x !== undefined; x = this.now) {
        if (x === '_') { this.i++; sub = this.argument(face); } else if (x === '^') { this.i++; raise(this.argument(face)); } else if (x === "'") { this.i++; raise(word('′')); } else if (x === ' ') {
          let k = this.i; while (this.c[k] === ' ') k++;
          if (this.c[k] !== '_' && this.c[k] !== '^') break;
          this.i = k;
        } else break;
      }
      if (sub || sup) n = { t: 'script', on: n, sub: sub && label(sub), sup };
      out.push(n);
    }
    this.depth--;
    return out.length === 1 ? out[0] : { t: 'row', of: out };
  }
  argument(face: Face): Node { this.blank(); return this.atom(face, true) ?? { t: 'row', of: [] }; }
  group(): string {
    this.blank();
    if (this.now !== '{') { const x = this.now ?? ''; this.i++; return x; }
    const from = this.i + 1;
    for (let d = 0; this.i < this.c.length; this.i++) { if (this.now === '{') d++; else if (this.now === '}' && --d === 0) return this.c.slice(from, this.i++).join(''); }
    return this.c.slice(from).join('');
  }
  name(): string {
    this.i++;
    const x = this.now;
    if (x === undefined) return '';
    if (!letter(x)) { this.i++; return x; }
    const from = this.i; while (letter(this.now)) this.i++;
    return this.c.slice(from, this.i).join('');
  }
  fence(): string { this.blank(); const x = this.now; if (x === undefined) return '.'; if (x === '\\') return mark(this.name())?.[0] ?? ''; this.i++; return x === '<' ? '⟨' : x === '>' ? '⟩' : x; }

  atom(face: Face, single: boolean): Node | null {
    const x = this.now;
    if (x === undefined) return null;
    if (' \n\t&'.includes(x) || x === '}') { this.i++; return null; }
    if (x === '~') { this.i++; return { t: 'space', em: 0.25 }; }
    if (x === '{') { this.i++; const n = this.row(face, () => this.now === '}'); this.i++; return n; }
    if (x === '\\') return this.command(this.name(), face);
    if (x === '_' || x === '^') return { t: 'row', of: [] };
    if (digit(x)) {
      const from = this.i++;
      if (single) return word(x, 'ord', true);
      const thousands = (k: number) => this.c.slice(k + 1, k + 4).length === 3 && this.c.slice(k + 1, k + 4).every(digit) && !digit(this.c[k + 4]);
      for (let y = this.now; digit(y) || ((y === '.' || y === ',') && digit(this.c[this.i + 1]) && !(y === ',' && !thousands(this.i))); y = this.now) this.i++;
      // 5e-4는 한 덩어리의 수다
      if (this.now === 'e' || this.now === 'E') { let j = this.i + 1; if (this.c[j] === '-' || this.c[j] === '+') j++; if (digit(this.c[j]) && (j > this.i + 1 || !letter(this.c[j + 1]))) { while (digit(this.c[j])) j++; this.i = j; } }
      return word(this.c.slice(from, this.i).join('').replaceAll('-', '−'), 'ord', true);
    }
    this.i++;
    const sym = (s: string, k: Sort): Node => ({ t: 'sym', s, k, face });
    if (letter(x)) return sym(x, 'ord');
    if (x === '-' || x === '−') return sym('−', 'bin');
    if (x === '*') return sym('∗', 'bin');
    if ('+×·±⋅⊙⊗'.includes(x)) return sym(x, 'bin');
    if ('=<>≤≥≠≈∼∝∈→≡≪≫:'.includes(x)) return sym(x, 'rel');
    if (',;'.includes(x)) return sym(x, 'punct');
    if ('(['.includes(x)) return sym(x, 'open');
    if (')]!'.includes(x)) return sym(x, 'close');
    if ('∑∏∫'.includes(x)) return sym(x, 'op');
    return GREEKS.has(x) || '/|'.includes(x) ? sym(x, 'ord') : word(x);
  }

  command(n: string, face: Face): Node | null {
    const g = own(GREEK, n), m = mark(n), gap = own(GAPS, n), f = own(FACES, n), hat = own(HATS, n);
    if (g) return { t: 'sym', s: g, k: 'ord', face: /^[A-Z]/.test(n) && face === 'italic' ? 'roman' : face };
    if (m) return { t: 'sym', s: m[0], k: m[1], face: 'roman' };
    if (gap !== undefined) return { t: 'space', em: gap };
    if (NAMES.has(n)) return word(n === 'argmin' ? 'arg min' : n === 'argmax' ? 'arg max' : n, 'op');
    if (f) return n === 'rm' || n === 'bf' ? null : f === 'roman' ? this.upright() : this.argument(f);
    if (TEXTS.has(n)) { if (this.now === '*') this.i++; return word(this.group(), n === 'operatorname' ? 'op' : 'ord'); }
    if (hat) return { t: 'accent', s: hat, on: this.argument(face) };
    if (SILENT.has(n) || n === '') return null;
    switch (n) {
      case 'frac': case 'dfrac': case 'tfrac': case 'cfrac': { const a = this.argument(face), b = this.argument(face); return { t: 'frac', a, b, bar: true }; }
      case 'binom': { const a = this.argument(face), b = this.argument(face); return { t: 'fence', l: '(', on: { t: 'frac', a, b, bar: false }, r: ')' }; }
      case 'sqrt': { this.blank(); let d: Node | undefined; if (this.now === '[') { this.i++; d = this.row(face, () => this.now === ']'); this.i++; } return { t: 'root', on: this.argument(face), n: d }; }
      case 'left': { const l = this.fence(), on = this.row(face, () => this.at('\\right') && !letter(this.c[this.i + 6])); if (this.i < this.c.length) this.i += 6; return { t: 'fence', l, on, r: this.fence() }; }
      case 'right': this.fence(); return null;
      case 'bar': case 'overline': return { t: 'line', on: this.argument(face), under: false };
      case 'underline': return { t: 'line', on: this.argument(face), under: true };
      case 'underbrace': case 'overbrace': return this.argument(face);
      case 'overset': case 'stackrel': { const over = this.argument(face), on = this.argument(face); return { t: 'stack', on, over }; }
      case 'underset': { const under = this.argument(face), on = this.argument(face); return { t: 'stack', on, under }; }
      case 'not': { const a = this.argument(face); return a.t === 'sym' ? { ...a, s: a.s === '=' ? '≠' : a.s === '∈' ? '∉' : `${a.s}\u0338` } : a; }
      case 'bmod': return word('mod', 'bin');
      case 'pmod': return { t: 'row', of: [{ t: 'space', em: 0.4 }, { t: 'fence', l: '(', on: { t: 'row', of: [word('mod', 'op'), { t: 'space', em: 0.17 }, this.argument(face)] }, r: ')' }] };
      case 'label': case 'tag': case 'ref': case 'color': case 'end': this.group(); return null;
      case 'begin': return this.grid(face);
      case '\\': return { t: 'space', em: 0.6 };
      default: return word(n);
    }
  }
  /** \mathrm 안의 글자는 이름이라 붙여 쓴다. 안에 명령이 있으면 풀어서 읽는다. */
  private upright(): Node { const t = this.group(); if (!/[\\_^]/.test(t)) return word(t); const p = new Parser(t); p.depth = this.depth; return p.row('roman'); }
  private grid(face: Face): Node {
    const env = this.group().replaceAll('*', '');
    if (env === 'array') this.group();
    const from = this.i; let j = from;
    for (let d = 1; j < this.c.length; j++) { if (this.at('\\begin', j)) d++; else if (this.at('\\end', j) && --d === 0) break; }
    const body = this.c.slice(from, j).join('');
    this.i = j; if (this.i < this.c.length) { this.name(); this.group(); }
    const rows = body.split('\\\\').filter((r) => r.trim()).map((r) => r.split('&').map((t) => { const p = new Parser(t); p.depth = this.depth + 1; return p.row(face); }));
    const on: Node = { t: 'grid', rows, left: env === 'cases' || env.startsWith('align') || env === 'split' }, fence = ({ pmatrix: '()', bmatrix: '[]', vmatrix: '||', cases: '{.' } as Record<string, string>)[env];
    return fence ? { t: 'fence', l: fence[0], on, r: fence[1] } : on;
  }
}
/** 두 글자가 넘는 아래첨자는 변수들의 곱이 아니라 이름이므로 곧게 쓴다 */
function label(n: Node): Node {
  if (n.t !== 'row' || n.of.length < 3 || !n.of.every((x) => x.t === 'sym' && x.face === 'italic' && letter(x.s))) return n;
  return word(n.of.map((x) => (x as { s: string }).s).join(''));
}
export const readMath = (s: string): Node => new Parser(s).row('italic');

const START: Partial<Record<Face, number>> = { bold: 0x1d400, boldItalic: 0x1d468, script: 0x1d49c, double: 0x1d538, fraktur: 0x1d504 };
const HOLES: Partial<Record<Face, Record<string, string>>> = {
  script: { B: 'ℬ', E: 'ℰ', F: 'ℱ', H: 'ℋ', I: 'ℐ', L: 'ℒ', M: 'ℳ', R: 'ℛ', e: 'ℯ', g: 'ℊ', o: 'ℴ' },
  double: { C: 'ℂ', H: 'ℍ', N: 'ℕ', P: 'ℙ', Q: 'ℚ', R: 'ℝ', Z: 'ℤ' }, fraktur: { C: 'ℭ', H: 'ℌ', I: 'ℑ', R: 'ℜ', Z: 'ℨ' },
};
/** 글자를 수식 글꼴의 모양으로 바꾼다. 기울임은 MathML이 알아서 한다. */
export function shape(s: string, face: Face): string {
  const hole = HOLES[face]?.[s], start = START[face], u = s.codePointAt(0)!;
  if (hole || !start || [...s].length > 1) return hole ?? s;
  if (u >= 65 && u <= 90) return String.fromCodePoint(start + u - 65);
  if (u >= 97 && u <= 122) return String.fromCodePoint(start + 26 + u - 97);
  const g = face === 'bold' ? 0x1d6c2 : face === 'boldItalic' ? 0x1d736 : 0;
  return g && u >= 0x3b1 && u <= 0x3c9 ? String.fromCodePoint(g + u - 0x3b1) : s;
}
