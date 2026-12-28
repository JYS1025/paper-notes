import test from 'node:test';
import assert from 'node:assert/strict';
import { readDocument, sentencesIn, pieces } from '../src/lib/sentences.ts';
import { flow, isHeading, recase, unnumber, unpage, wordsOf } from '../src/lib/text.ts';
import { align } from '../src/lib/align.ts';
import type { PageText } from '../src/lib/layout.ts';

/** [글, x, y, 폭, 글씨 크기] 줄들로 쪽을 만든다 */
type L = [text: string, x: number, y: number, w: number, h?: number];
const page = (lines: L[]): PageText => {
  let at = 0;
  return { text: lines.map((l) => l[0]).join('\n'), width: 612, height: 792, lines: lines.map(([t, x, y, w, h = 10]) => { const start = at; at += t.length + 1; return { start, end: start + t.length, x, y, w, h, tail: { x, y, w } }; }) };
};
const prose = (y: number, n: number, x = 72): L[] => Array.from({ length: n }, (_, i) => [`The update keeps the original weights fixed and learns a small part number${'abcdefghij'[i]}.`, x, y + i * 13, 440]);
const text = (p: PageText[]) => readDocument(p).sentences;

const P1 = page([
  ['Published at TEST 2026', 72, 40, 120], ['Adapting Large Models', 150, 100, 300, 17], ['with Small Updates', 170, 122, 260, 17], ['Ada Example', 250, 160, 90],
  ['Abstract', 280, 200, 50], ...prose(220, 4), ['1 Introduction', 72, 300, 100, 13], ...prose(325, 4),
  ['We write the update as follows and keep the first matrix frozen', 72, 377, 440], ['h = W0x + BAx, (3)', 220, 398, 150], ['where the rank is small and the second matrix starts at zero.', 72, 419, 440],
  ['Our method does not need more memory than the original', 72, 432, 440], ['1Code is available online.', 80, 690, 200, 8], ['1', 303, 740, 5],
]);
const P2 = page([
  ['Published at TEST 2026', 72, 40, 120], ['0.2 0.4 0.6', 200, 80, 100, 7], ['Figure 1: Accuracy as the rank grows. Higher is better.', 130, 110, 300],
  ['model does during training.', 72, 150, 160], ...prose(163, 3), ['2 METHOD', 250, 230, 80], ...prose(250, 3),
  ['References', 72, 330, 80, 13], ['[1] A. Smith and B. Lee. Intrinsic dimension. In Proc. ICLR, vol. 9,', 72, 350, 440], ['no. 3, pp. 1-12, 2018.', 90, 363, 150], ['[2] C. Kim. Adapters. J. Mach. Learn. Res., 2020.', 72, 380, 400], ['2', 303, 740, 5],
]);

test('쪽 머리글과 번호를 빼고 첫 쪽의 큰 글씨를 제목으로 읽는다', () => {
  const d = readDocument([P1, P2]);
  assert.equal(d.title, 'Adapting Large Models with Small Updates');
  assert.ok(!d.sentences.some((s) => /Published at|Ada Example/.test(s.text)));
  assert.deepEqual(d.sections.map((s) => s.title), ['Abstract', '1 Introduction', '2 METHOD', 'References']);
});

test('쪽과 그림을 건너 이어지는 문장을 하나로 잇는다', () => {
  const s = text([P1, P2]), one = s.find((x) => /does not need more memory/.test(x.text))!;
  assert.equal(one.text, 'Our method does not need more memory than the original model does during training.');
  assert.deepEqual(pieces(one).map((p) => p.page), [0, 1]);
  const at = P2.text.indexOf('model does');
  assert.deepEqual(sentencesIn(s, 1, at, at + 5).map((x) => x.n), [one.n]);
});

test('떨어진 수식은 번호로 보여 주고 절 제목으로 보지 않는다', () => {
  assert.ok(text([P1, P2]).some((s) => s.text === 'We write the update as follows and keep the first matrix frozen [Eq. 3] where the rank is small and the second matrix starts at zero.'));
  assert.ok(!isHeading('h = W0x +'));
  assert.ok(!isHeading('a pretrained network can be adapted'));
  assert.ok(isHeading('IV. EXPERIMENTS'));
});

test('그림 설명과 각주와 참고문헌을 본문과 나눈다', () => {
  const s = text([P1, P2]), of = (k: string) => s.filter((x) => x.aside === k).map((x) => x.text);
  assert.deepEqual(of('caption'), ['Figure 1: Accuracy as the rank grows.', 'Higher is better.']);
  assert.deepEqual(of('note'), ['Code is available online.']);
  assert.deepEqual(of('ref'), ['[1] A. Smith and B. Lee. Intrinsic dimension. In Proc. ICLR, vol. 9, no. 3, pp. 1-12, 2018.', '[2] C. Kim. Adapters. J. Mach. Learn. Res., 2020.']);
});

test('심사용 원고의 줄 번호를 지우고 글자 자리는 그대로 둔다', () => {
  const src = Array.from({ length: 40 }, (_, i) => `${100 + i} line${i % 2 ? ' of the param' : ' has 12 layers'}`).join('\n').replace('of the param\n102 line has', 'of the param102 eter has');
  const [out] = unnumber([src]);
  assert.equal(out.length, src.length);
  assert.ok(!/1[0-3]\d/.test(out));
  assert.ok(out.includes('has 12 layers'));
  assert.match(flow(out), /of the parameter/);
  assert.deepEqual(unnumber(['We use 12 layers.\nThe rank is 4']), ['We use 12 layers.\nThe rank is 4']);
});

test('사라진 붙임표를 같은 논문의 표기로 되돌리고 각주 번호를 뗀다', () => {
  const w = wordsOf(['a low-dimensional update']);
  assert.equal(flow('learns a lowdimensional correction.1 We follow', w), 'learns a low-dimensional correction. We follow');
  assert.equal(flow('a rank of 0.5 and Table 2.'), 'a rank of 0.5 and Table 2.');
});

test('번역본에서 그림 자리가 달라도 본문과 설명의 짝이 맞는다', () => {
  const mk = (list: [string, 'caption' | undefined][]) => list.map(([t, aside], n) => ({ n, page: 0, start: 0, end: 1, text: t, section: '', ...(aside ? { aside } : {}) }));
  const en = mk([['We use rank 4 on GPT-3.', undefined], ['Figure 2: Accuracy on MNLI.', 'caption'], ['It adds 0.5% to SST-2.', undefined]]);
  const ko = mk([['그림 2: MNLI의 정확도.', 'caption'], ['GPT-3에서 랭크 4를 쓴다.', undefined], ['SST-2에서 0.5% 오른다.', undefined]]);
  assert.deepEqual(align(en, ko).map((p) => [p.en, p.ko]), [[[0], [1]], [[1], [0]], [[2], [2]]]);
});

test('그림 속 번호와 본문의 대문자 시작을 절 제목으로 보지 않는다', () => {
  const p = page([
    ['1 Introduction', 72, 60, 100, 13], ...prose(85, 3), ['2 Method', 72, 140, 100, 13], ['2.1 Setup', 72, 165, 80, 11], ...prose(185, 3),
    ['A Generalization of the Method. A more general form', 72, 240, 440], ['2 OOD: 3 OOD: 4', 200, 300, 90, 12], ['Standard Prompting', 200, 330, 90, 14], ...prose(380, 3),
    ['3 Results', 72, 440, 100, 13], ...prose(465, 3), ['References', 72, 520, 80, 13], ['[1] A. Smith. Rank. 2018.', 72, 540, 300], ['A Details', 72, 580, 100, 13], ...prose(605, 2),
  ]);
  assert.deepEqual(readDocument([p]).sections.map((s) => [s.title, s.depth]), [['1 Introduction', 0], ['2 Method', 0], ['2.1 Setup', 1], ['3 Results', 0], ['References', 0], ['A Details', 0]]);
});

test('쪽 끝에서 갈라진 단어에 붙은 쪽 번호를 지운다', () => {
  const [a, b, c] = unpage(['first page\n7', 'a large lan8', 'guage model\n9']);
  assert.equal(flow(`${b}\n${c.split('\n')[0]}`), 'a large language model');
  assert.equal(a, 'first page\n7');
  assert.equal(b.length, 'a large lan8'.length);
});

test('문단 앞 굵은 소제목과 분수가 있는 줄을 제대로 나눈다', () => {
  const p = page([
    ['1 Introduction', 72, 60, 100, 13], ...prose(85, 2), ['Residual Dropout We apply dropout to the output of each layer here.', 72, 130, 440],
    ['We then scale the update by the value a', 72, 143, 180], ['r', 248, 149, 4, 6], [', where a is a constant in our case.', 254, 143, 160], ['See Appendix A. While paged optimizers are critical, we list the updates.A simple variant is next.', 72, 156, 440],
  ]);
  p.lines[3].lead = p.lines[3].start + 'Residual Dropout '.length;
  assert.deepEqual(readDocument([p]).sentences.slice(2).map((s) => s.text), ['Residual Dropout', 'We apply dropout to the output of each layer here.', 'We then scale the update by the value a r , where a is a constant in our case.', 'See Appendix A.', 'While paged optimizers are critical, we list the updates.', 'A simple variant is next.']);
});

test('전부 대문자인 제목을 본문의 표기로 바꾼다', () => {
  assert.equal(recase('LORA: LOW-RANK ADAPTATION OF GPT-3', 'We call it LoRA. LoRA is a low rank adaptation of GPT-3.'), 'LoRA: Low-Rank Adaptation of GPT-3');
  assert.equal(recase('Attention Is All You Need', 'attention'), 'Attention Is All You Need');
});
