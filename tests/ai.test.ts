import test from 'node:test';
import assert from 'node:assert/strict';
import { blocks, readSummary, readTurns } from '../src/lib/ai.ts';
import { readMath, type Node } from '../src/lib/math.ts';
import { readFileSync } from 'node:fs';
import { runs } from '../src/lib/rich.ts';
import { HEAD } from '../src/lib/visual.ts';

/** 읽은 글을 짧게 적는다: **굵게**, `코드`, ⟪수식⟫ */
const show = (s: string, open = false) => runs(s, open).map((r) => { const t = r.math ? `⟪${r.text}⟫` : r.code ? `\`${r.text}\`` : r.italic ? `/${r.text}/` : r.text; return r.bold ? `<${t}>` : t; }).join('');
const math = (s: string) => { const f = (n: Node): string => { switch (n.t) { case 'sym': case 'word': return n.s; case 'row': return n.of.map(f).join(' '); case 'script': return `${f(n.on)}${n.sub ? `_{${f(n.sub)}}` : ''}${n.sup ? `^{${f(n.sup)}}` : ''}`; case 'frac': return `(${f(n.a)})/(${f(n.b)})`; case 'root': return `√(${f(n.on)})`; case 'fence': return `${n.l}${f(n.on)}${n.r}`; case 'accent': return `${f(n.on)}${n.s}`; case 'line': return `‾${f(n.on)}`; case 'stack': return f(n.on); case 'space': return '␣'; case 'grid': return n.rows.map((r) => r.map(f).join('&')).join(';'); } }; return f(readMath(s)); };

test('AI 글: 조사가 붙은 굵은 글씨와 수식을 읽는다', () => {
  assert.equal(show('**LoRA(저랭크)**는 `r=4`에서 \\(W_0 + BA\\)를 쓴다'), '<LoRA(저랭크)>는 `r=4`에서 ⟪W_0 + BA⟫를 쓴다');
  assert.equal(show('$5와 $10, 그리고 $x_i$'), '$5와 $10, 그리고 ⟪x_i⟫');
  assert.equal(show('학습률 10^-4, N_opt, a_long_name, 2 * 3 * 4'), '학습률 ⟪10^{-4}⟫, ⟪N_{\\mathrm{opt}}⟫, a_long_name, 2 * 3 * 4');
  assert.equal(show('손실 \\alpha_t 와 \\unknown'), '손실 ⟪\\alpha_t⟫ 와 \\unknown');
  assert.equal(show('받는 중 **굵게 \\(a+', true), '받는 중 <굵게 >');
});
test('AI 글: LaTeX를 읽는다', () => {
  assert.equal(math('\\frac{\\alpha}{r} B A^{\\top} x'), '(α)/(r) B A^{⊤} x');
  assert.equal(math('L_{total} = \\sum_{i=1}^{N} \\hat{y}_i'), 'L_{total} = ∑_{i = 1}^{N} yˆ_{i}');
  assert.equal(math('5e-4 \\times 1,000 \\leq \\sqrt{d_k}'), '5e−4 × 1,000 ≤ √(d_{k})');
  assert.equal(math('\\begin{cases} a & b \\\\ c & d \\end{cases} \\left( x \\right)'), '{a&b;c&d. (x)');
  // 덜 닫히거나 지나치게 겹친 것도 끝난다
  for (const s of ['{'.repeat(3000), '\\frac{'.repeat(500), '\\left('.repeat(400), '\\begin{a}'.repeat(200), '^_^_', '\\']) assert.ok(math(s) !== undefined);
});
test('AI 글: 답을 덩이로 나누고 번호를 뗀다', () => {
  assert.deepEqual(blocks('# 방법\n첫 문단 [[4, 5]]\n이어진 줄 [[5]]\n\n- 항목 [[7]]\n2. 둘째\n```\na\nb\n```'), [
    { kind: 'title', text: '방법', ids: [] }, { kind: 'text', text: '첫 문단 이어진 줄', ids: [4, 5] }, { kind: 'item', text: '항목', ids: [7] }, { kind: 'item', text: '2. 둘째', ids: [] }, { kind: 'code', text: 'a\nb', ids: [] }]);
  assert.equal(blocks('받는 중 [[12, ', false)[0].text, '받는 중');
});
test('AI 기록: Mac이 적은 요약과 대화를 읽는다', () => {
  const s = readSummary({ lang: 'en', order: [{ id: 'A', title: '가', lines: ['1', '없음'] }, { id: 'B', title: '나', lines: [] }], 'line:1': { part: 'A', text: '하나', proofs: [] }, 'line:2': { part: 'A', text: '둘' }, 'line:3': { part: '사라진 묶음', text: '셋' }, 'line:4': null })!;
  assert.deepEqual(s.parts.map((p) => p.lines.map((l) => l.text)), [['하나', '둘'], ['셋']]);
  assert.equal(readSummary({ paperId: 'p', order: null }), null); assert.equal(readSummary(undefined), null);
  assert.deepEqual(readTurns({ 'turn:b': { who: 'ai', text: '답', at: 2 }, 'turn:a': { who: 'me', text: '물음', at: 1 }, 'turn:c': null }).map((t) => t.text), ['물음', '답']);
});
test('AI 그림: 두 앱이 같은 틀을 쓴다', () => {
  const swift = readFileSync(new URL('../apple/PaperKit/Sources/PaperKit/Visual.swift', import.meta.url), 'utf8');
  assert.equal(swift.match(/static let head = #"""\n([\s\S]*?)\n"""#/)![1], HEAD);
  assert.match(HEAD, /default-src 'none'/);
});
test('AI 그림: 답에서 그림을 떼어 읽는다', () => {
  const r = '먼저 글 [[1]]\n\n```visual 흐름\n<p>a</p>\n<script>const m=[[1,2],[3]]</script>\n```\n뒤의 글 [[2]]';
  assert.deepEqual(blocks(r), [{ kind: 'text', text: '먼저 글', ids: [1] }, { kind: 'visual', text: '<p>a</p>\n<script>const m=[[1,2],[3]]</script>', ids: [], name: '흐름', open: false }, { kind: 'text', text: '뒤의 글', ids: [2] }]);
  assert.deepEqual(blocks('```visual\n', false), [{ kind: 'visual', text: '', ids: [], name: '그림', open: true }]);
  assert.equal(blocks('```html 표\n<b>x</b>\n```')[0].kind, 'visual'); assert.equal(blocks('```python\nx=1\n```')[0].kind, 'code');
});
