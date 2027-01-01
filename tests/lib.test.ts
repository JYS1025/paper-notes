import test from 'node:test';
import assert from 'node:assert/strict';
import { splitDocument, isHeading, sentencesIn } from '../src/lib/sentences.ts';
import { align, anchors, likeness, pairsFromFile, counterpart } from '../src/lib/align.ts';
import { kindFromColor } from '../src/lib/kinds.ts';

const EN = `4.1 Low-rank update matrices
Over-parametrized models live on a low intrinsic
dimension (Li et al., 2018). We assume the change has rank r. On GPT-3 175B, it cuts trainable parameters by 10,000 times, e.g. for NLG.
After training, BA can be merged into W0.
4.2 Applying it
We adapt only the attention weights.`;
const KO = `4.1 저랭크 갱신 행렬
파라미터가 많은 모델은 낮은 내재 차원 위에 있다(Li et al., 2018). 변화의 랭크가 r이라고 가정한다. GPT-3 175B에서는 학습 파라미터를 10,000배 줄인다. NLG가 그 예다.
학습이 끝나면 BA를 W0에 합칠 수 있다.
4.2 적용하기
어텐션 가중치만 바꾼다.`;

test('문장을 나누고 절 제목을 붙인다', () => {
  const s = splitDocument([EN]);
  assert.deepEqual(s.map((x) => x.text), [
    'Over-parametrized models live on a low intrinsic dimension (Li et al., 2018).',
    'We assume the change has rank r.',
    'On GPT-3 175B, it cuts trainable parameters by 10,000 times, e.g. for NLG.',
    'After training, BA can be merged into W0.',
    'We adapt only the attention weights.',
  ]);
  assert.equal(s[0].section, '4.1 Low-rank update matrices');
  assert.equal(s[4].section, '4.2 Applying it');
  for (const x of s) assert.equal(EN.slice(x.start, x.end).replace(/\s+/g, ' '), x.text);
});

test('숫자로 시작하는 본문을 제목으로 보지 않는다', () => {
  assert.ok(isHeading('3 Experiments'));
  assert.ok(isHeading('Abstract'));
  assert.ok(isHeading('5.2 실험 결과'));
  assert.ok(!isHeading('3 of the models failed'));
  assert.ok(!isHeading('2018 was the first year.'));
});

test('범위가 걸친 문장을 찾는다', () => {
  const s = splitDocument([EN]);
  assert.deepEqual(sentencesIn(s, 0, s[1].start + 3, s[2].start + 5).map((x) => x.n), [1, 2]);
});

test('숫자와 약어를 닻으로 삼아 짝을 맞춘다', () => {
  assert.deepEqual([...anchors('On GPT-3 175B, LoRA cuts 10,000')].sort(), ['10000', '175b', 'gpt-3', 'lora']);
  const en = splitDocument([EN]), ko = splitDocument([KO]);
  const p = align(en, ko);
  const of = (n: number) => counterpart(p, 'en', n)!.ids.map((i) => ko[i].text);
  assert.match(of(0)[0], /내재 차원/);
  assert.match(of(1)[0], /랭크가 r/);
  assert.deepEqual(of(2).length, 2);
  assert.match(of(3)[0], /합칠 수 있다/);
  assert.match(of(4)[0], /어텐션/);
});

test('번역 세션의 짝 파일을 띄어쓰기 차이와 관계없이 읽는다', () => {
  const en = splitDocument([EN]), ko = splitDocument([KO]);
  const r = pairsFromFile({ pairs: [
    { en: ['On GPT-3 175B,  it cuts trainable parameters by 10,000 times, e.g. for NLG'], ko: ['GPT-3 175B에서는 학습 파라미터를 10,000배 줄인다. NLG가 그 예다.'] },
    { en: ['A sentence that is not there.'], ko: ['없는 문장이다.'] },
  ] }, en, ko);
  assert.deepEqual(r.pairs, [{ en: [2], ko: [2, 3], sure: true }]);
  assert.equal(r.missing, 1);
});

test('긴 논문도 빠르게 맞추고 빠진 문장을 견딘다', () => {
  const mk = (n: number, f: (i: number) => string) => splitDocument([Array.from({ length: n }, (_, i) => f(i)).join(' ')]);
  const en = mk(600, (i) => `Sentence number ${i} reports the value ${i * 7} for model M${i}.`);
  const ko = mk(600, (i) => (i === 300 ? '' : `${i}번째 문장은 모델 M${i}의 값 ${i * 7}을 보고한다.`));
  const t = performance.now(), p = align(en, ko);
  assert.ok(performance.now() - t < 3000);
  const right = p.filter((q) => ko[q.ko[0]]?.text.startsWith(`${en[q.en[0]].text.match(/\d+/)![0]}번째`)).length;
  assert.ok(right / en.length > 0.98, `맞은 비율 ${right / en.length}`);
});

test('다른 앱의 형광펜 색을 가까운 뜻으로 읽는다', () => {
  assert.equal(kindFromColor('#ffff00'), 'key');
  assert.equal(kindFromColor('#00ff00'), 'method');
  assert.equal(kindFromColor('#3399ff'), 'result');
  assert.equal(kindFromColor('#ff66aa'), 'question');
  assert.equal(kindFromColor('#cccccc'), null);
  assert.equal(kindFromColor(null), null);
});

import { cut, rows, toMarkdown } from '../src/lib/note.ts';
import type { Mark } from '../src/db.ts';
import { parse, url } from '../src/route.ts';

const mark = (m: Partial<Mark>): Mark => ({ id: 'm', updatedAt: 0, paperId: 'p', fileId: 'f', lang: 'en', key: '', subtype: 'highlight', page: 0, kind: 'key', quote: '', sentences: [], memo: '', y: 0, createdAt: 0, ...m });

test('문장 안에서 칠한 부분만 가려낸다', () => {
  assert.deepEqual(cut('We assume the change has rank r.', 'change  has\nrank'), [{ text: 'We assume the ', on: false }, { text: 'change has rank', on: true }, { text: ' r.', on: false }]);
  assert.deepEqual(cut('짧은 문장', '짧은 문장'), [{ text: '짧은 문장', on: true }]);
});

test('번역본에서 칠해도 노트에는 영어 원문과 앞뒤 문장이 나온다', () => {
  const en = splitDocument([EN]), ko = splitDocument([KO]), pairs = align(en, ko);
  const [r] = rows([mark({ lang: 'ko', sentences: [1], quote: ko[1].text, memo: '왜?' })], { en, ko }, pairs);
  assert.equal(r.parts[0].text, 'We assume the change has rank r.');
  assert.match(r.before, /^Over-parametrized/);
  assert.match(r.after, /^On GPT-3/);
  assert.equal(r.section, '4.1 Low-rank update matrices');
  assert.equal(r.other, ko[1].text);
  assert.ok(!r.missing);
});

test('원문이 없으면 칠한 번역 문장을 그대로 둔다', () => {
  const ko = splitDocument([KO]);
  const [r] = rows([mark({ lang: 'ko', sentences: [1], quote: ko[1].text })], { ko }, []);
  assert.ok(r.missing);
  assert.equal(r.parts[0].text, ko[1].text);
});

test('이미 칠한 문장은 앞뒤 문맥에 되풀이하지 않는다', () => {
  const en = splitDocument([EN]);
  const list = rows([mark({ id: 'a', sentences: [0], quote: en[0].text }), mark({ id: 'b', sentences: [1], quote: en[1].text })], { en }, []);
  assert.equal(list[1].before, '');
  assert.equal(list[0].after, '');
  assert.match(toMarkdown('T', list, () => '핵심', []), /## 4\.1 Low-rank update matrices\n\n> ==Over/);
});

test('주소와 창이 서로 바뀐다', () => {
  for (const r of [{ view: 'library', filter: 'all' }, { view: 'graph', folder: undefined }, { view: 'paper', id: 'x1', tab: 'read', both: true }, { view: 'paper', id: 'x1', tab: 'note', both: false }] as const) assert.deepEqual(parse(url(r)), r);
  assert.deepEqual(parse(''), { view: 'library', filter: 'all' });
});

test('줄 끝에서 갈라진 단어를 잇고, 문단 중간의 글자를 제목으로 보지 않는다', () => {
  const s = splitDocument(['3.1 Update matrices\nWe learn a small low-rank up\u2010\ndate instead. We use zero for\nB. The update BA is therefore zero at the beginning of\ntraining.\n3.2 Next\nDone here.']);
  assert.equal(s[0].text, 'We learn a small low-rank update instead.');
  assert.deepEqual([...new Set(s.map((x) => x.section))], ['3.1 Update matrices', '3.2 Next']);
});

test('저자 줄 뒤에 오는 초록도 제목으로 본다', () => {
  assert.equal(splitDocument(['A Title\nSome Author\nAbstract\nWe study it.'])[1].section, 'Abstract');
  assert.equal(splitDocument(['제목\n저자\n초록\n연구한다.'])[1].section, '초록');
});

test('한국어 단어가 줄 끝에서 갈라져도 같은 논문의 낱말로 잇는다', () => {
  const s = splitDocument(['모든 가중\n치를 갱신해야 한다. 우리는 원래 가중치를 고정하고 작\n은 변화량만 학습하는 방법을 쓴다. 이 변화\n량은 여러 후속\n작업에 쓰며, 원래 가중치에 더한다. 지연이\n늘지 않는다.']);
  assert.deepEqual(s.map((x) => x.text), ['모든 가중치를 갱신해야 한다.', '우리는 원래 가중치를 고정하고 작은 변화량만 학습하는 방법을 쓴다.', '이 변화량은 여러 후속 작업에 쓰며, 원래 가중치에 더한다.', '지연이 늘지 않는다.']);
});

/** 숫자와 이름이 든 문장들. 번역은 말만 바꾸고 숫자와 이름은 그대로 둔다. */
const body = (from: number, to: number, ko = false, seed = 'Net') => Array.from({ length: to - from }, (_, i) => ({ text: ko ? `${seed}${from + i}은 ${(from + i) * 7}에서 ${from + i}.5%를 얻는다.` : `${seed}${from + i} reaches ${from + i}.5% on ${(from + i) * 7}.` }));
test('번역본이 남의 arXiv 번호를 인용해도 원문을 알아본다', () => {
  const en = [{ text: 'arXiv:2502.02732v3' }, ...body(0, 60)], ko = [...body(0, 60, true), { text: '참고문헌 arXiv:2407.21783' }], l = likeness(ko, en);
  assert.ok(l.same && l.sure);
});
test('일부만 번역한 글은 묻고, 다른 논문은 묶지 않는다', () => {
  const half = likeness(body(0, 26, true), body(0, 60)); assert.ok(half.same && !half.sure);
  assert.equal(likeness(body(0, 60, true), body(0, 60, false, 'Other').map((s, i) => ({ text: s.text.replaceAll(String(i * 7), String(i * 11 + 1000)).replace(`${i}.5%`, `${i}.25%`) }))).same, false);
  // 짧은 글이 그것을 다룬 긴 논문에 모두 들어 있어도 같은 논문이 아니다
  assert.equal(likeness(body(0, 8, true), body(0, 200)).same, false); assert.equal(likeness(body(0, 1), body(0, 1)).same, false);
});
test('번역본에 참고문헌이 없어도 알아보고, 더 잘 맞는 쪽의 점수가 높다', () => {
  const refs = body(500, 700).map((s) => ({ ...s, aside: 'ref' })), full = likeness(body(0, 60, true), [...body(0, 60), ...refs]); assert.ok(full.sure); assert.ok(full.score > likeness(body(0, 60, true), body(0, 45)).score);
});
