/** 형광펜 색의 뜻. 색만으로 구분하지 않도록 화면에는 항상 이름을 함께 쓴다(HIG Accessibility). */
export type Kind = 'key' | 'method' | 'result' | 'question';

export const KINDS: { id: Kind; name: string; color: string }[] = [
  { id: 'key', name: '핵심', color: '#ffe066' },
  { id: 'method', name: '방법', color: '#a8e6a1' },
  { id: 'result', name: '결과', color: '#a7d3ff' },
  { id: 'question', name: '의문', color: '#ffb3cc' },
];

export const kindOf = (id: Kind) => KINDS.find((k) => k.id === id)!;

const rgb = (hex: string) => [1, 3, 5].map((i) => parseInt(hex.slice(i, i + 2), 16));

function hue(hex: string): { h: number; s: number } {
  const [r, g, b] = rgb(hex).map((v) => v / 255);
  const max = Math.max(r, g, b), min = Math.min(r, g, b), d = max - min;
  if (d === 0) return { h: 0, s: 0 };
  const h = max === r ? ((g - b) / d + 6) % 6 : max === g ? (b - r) / d + 2 : (r - g) / d + 4;
  return { h: h * 60, s: d / max };
}

/** 다른 앱이 남긴 형광펜 색을 가장 가까운 뜻으로 읽는다. 회색이거나 애매하면 뜻을 정하지 않는다. */
export function kindFromColor(hex: string | null | undefined): Kind | null {
  if (!hex || !/^#[0-9a-f]{6}$/i.test(hex)) return null;
  const exact = KINDS.find((k) => k.color === hex.toLowerCase());
  if (exact) return exact.id;
  const { h, s } = hue(hex);
  if (s < 0.12) return null;
  const near = KINDS.map((k) => {
    const d = Math.abs(hue(k.color).h - h);
    return { id: k.id, d: Math.min(d, 360 - d) };
  }).sort((a, b) => a.d - b.d)[0];
  return near.d <= 35 ? near.id : null;
}
