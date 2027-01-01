import { createElement as h, Fragment, memo, type ReactElement, type ReactNode } from 'react';
import { readMath, shape, type Face, type Node } from '../lib/math';
import { runs } from '../lib/rich';

/** WebKit은 글자 위의 모자를 너무 높이 띄운다. 글자에 붙는 부호를 써서 제자리에 둔다. */
const SAFARI = /AppleWebKit/.test(navigator.userAgent) && !/Chrom|Edg/.test(navigator.userAgent), OVER: Record<string, string> = { 'ˆ': '\u0302', '˜': '\u0303', '˙': '\u0307', '¨': '\u0308', 'ˇ': '\u030c', '˘': '\u0306' };
const slant = (s: string, face: Face) => {
  const u = s.codePointAt(0)!;
  if (face !== 'italic') return shape(s, face);
  return s === 'h' ? 'ℎ' : u >= 65 && u <= 90 ? String.fromCodePoint(0x1d434 + u - 65) : u >= 97 && u <= 122 ? String.fromCodePoint(0x1d44e + u - 97) : u >= 0x3b1 && u <= 0x3c9 ? String.fromCodePoint(0x1d6fc + u - 0x3b1) : s;
};
const isOp = (n: Node): boolean => (n.t === 'word' && n.k === 'op') || (n.t === 'script' && isOp(n.on));
const opens = (n?: Node) => !n || n.t === 'fence' || n.t === 'space' || (n.t === 'sym' && n.k !== 'ord');
/** sin이나 log 같은 이름의 앞뒤를 조금 띈다 */
function row(of: Node[]): ReactNode[] {
  const gap = h('mspace', { width: '0.17em' });
  return of.flatMap((n, i) => [isOp(n) && i && !opens(of[i - 1]) ? gap : null, draw(n), isOp(n) && !opens(of[i + 1]) ? gap : null]);
}
/** 읽은 수식을 MathML로 바꾼다. 그리는 일은 브라우저가 한다. */
function draw(n: Node): ReactElement {
  switch (n.t) {
    case 'sym': {
      if (n.k === 'ord') return h('mi', n.face === 'roman' ? { mathvariant: 'normal' } : null, shape(n.s, n.face));
      return h('mo', n.k === 'bin' || n.k === 'rel' ? { form: 'infix' } : n.k === 'open' || n.k === 'close' ? { stretchy: 'false' } : null, n.s);
    }
    case 'word': return n.k === 'bin' ? h('mo', { form: 'infix' }, n.s) : n.num ? h('mn', null, n.s) : /\s/.test(n.s) ? h('mtext', null, n.s.replaceAll(' ', '\u00a0')) : h('mi', { mathvariant: 'normal' }, n.s);
    case 'row': return h('mrow', null, ...row(n.of));
    case 'script': return n.sub && n.sup ? h('msubsup', null, draw(n.on), draw(n.sub), draw(n.sup)) : n.sub ? h('msub', null, draw(n.on), draw(n.sub)) : h('msup', null, draw(n.on), draw(n.sup!));
    case 'frac': return h('mfrac', n.bar ? null : { linethickness: '0' }, draw(n.a), draw(n.b));
    case 'root': return n.n ? h('mroot', null, draw(n.on), draw(n.n)) : h('msqrt', null, draw(n.on));
    case 'fence': return h('mrow', null, n.l && n.l !== '.' ? h('mo', { fence: 'true', stretchy: 'true', form: 'prefix' }, n.l) : null, draw(n.on), n.r && n.r !== '.' ? h('mo', { fence: 'true', stretchy: 'true', form: 'postfix' }, n.r) : null);
    case 'accent':
      if (SAFARI && n.on.t === 'sym' && OVER[n.s]) return h('mi', null, slant(n.on.s, n.on.face) + OVER[n.s]);
      return h('mover', { accent: 'true' }, draw(n.on), h('mo', { stretchy: 'false' }, n.s));
    case 'line': return n.under ? h('munder', null, draw(n.on), h('mo', { stretchy: 'true' }, '_')) : h('mover', { accent: 'true' }, draw(n.on), h('mo', { stretchy: 'true' }, '‾'));
    case 'stack': return n.over ? h('mover', null, draw(n.on), draw(n.over)) : h('munder', null, draw(n.on), draw(n.under!));
    case 'space': return h('mspace', { width: `${n.em}em` });
    case 'grid': return h('mtable', { className: n.left ? 'left' : undefined }, ...n.rows.map((r) => h('mtr', null, ...r.map((c) => h('mtd', null, draw(c))))));
  }
}
/** 긴 수식은 =나 + 뒤에서 나누어 다음 줄로 넘어갈 수 있게 한다 */
const Formula = memo(function Formula({ text }: { text: string }) {
  const n = readMath(text), all = n.t === 'row' ? n.of : [n], parts: Node[][] = [[]];
  all.forEach((x, i) => { parts[parts.length - 1].push(x); if (all.length > 7 && x.t === 'sym' && (x.k === 'rel' || x.k === 'bin') && i > 0 && i < all.length - 1) parts.push([]); });
  return <>{parts.map((p, i) => <Fragment key={i}>{i > 0 && <wbr />}{h('math', null, h('mrow', null, ...row(p)))}</Fragment>)}</>;
});

/** AI가 쓴 글. 굵은 글씨와 수식을 꾸며 보여 준다. open은 아직 받는 중인 글이다. */
export const Rich = memo(function Rich({ text, open = false }: { text: string; open?: boolean }) {
  return <>{runs(text, open).map((r, i) => {
    const x = r.math ? <Formula key={i} text={r.text} /> : r.code ? <code key={i}>{r.text}</code> : r.italic ? <em key={i}>{r.text}</em> : <Fragment key={i}>{r.text}</Fragment>;
    return r.bold ? <strong key={i}>{x}</strong> : x;
  })}</>;
});
