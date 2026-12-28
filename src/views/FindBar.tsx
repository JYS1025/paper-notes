import { useSearch, useSearchState } from '@embedpdf/react/search';
import { DocumentGate, DocumentScope } from '@embedpdf/react/runtime';
import { useStageState } from '@embedpdf/react/stage';
import { ChevronDown, ChevronUp, Search, X } from 'lucide-react';
import { useEffect, useRef } from 'react';
import type { PdfFile } from '../db';
import { IconButton, mod } from '../ui/kit';

type Props = { file: PdfFile; other?: PdfFile; text: string; setText: (t: string) => void; onClose: () => void; toOther: () => void; focus: number };

export function FindBar(props: Props) {
  return <DocumentScope id={props.file.id}><DocumentGate><Bar {...props} /></DocumentGate></DocumentScope>;
}

function Bar({ file, other, text, setText, onClose, toOther, focus }: Props) {
  const search = useSearch(), { status, hitCount, activeHitIndex } = useSearchState(), box = useRef<HTMLInputElement>(null);
  const { currentPageIndex } = useStageState(), here = useRef(0);
  here.current = currentPageIndex;
  useEffect(() => { box.current?.focus(); box.current?.select(); }, [focus]);
  useEffect(() => {
    const id = setTimeout(() => {
      const want = text.trim();
      if (!want) { search.clear(); return; }
      const at = here.current;
      // 한국어 PDF는 단어 중간에서 줄이 바뀌므로 빈칸 차이를 무시하고 찾는다
      void search.search({ text: want, ignoreWhitespace: /[가-힣]/.test(want) }, { from: 0 }).then((r) => {
        // 목록은 앞쪽부터 늘어놓고, 처음 고르는 곳은 지금 읽는 쪽에서 가장 가까운 뒤쪽이다
        if (r.status === 'complete' && r.hitCount) search.goToHit(Math.max(0, search.listHits().findIndex((h) => h.pageIndex >= at)));
      }, () => {});
    }, 180);
    return () => clearTimeout(id);
  }, [text, search, file.id]);
  useEffect(() => () => search.clear(), [search]);
  useEffect(() => {
    const key = (e: KeyboardEvent) => { if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === 'g') { e.preventDefault(); if (e.shiftKey) search.previousHit(); else search.nextHit(); } };
    addEventListener('keydown', key);
    return () => removeEventListener('keydown', key);
  }, [search]);
  const none = !!text.trim() && status === 'complete' && !hitCount;
  return (
    <div className="find glass" role="search">
      <label className="search"><Search /><input ref={box} type="search" id="find" value={text} placeholder={file.lang === 'ko' ? '번역본에서 찾기' : '본문에서 찾기'} aria-label="본문에서 찾기" onChange={(e) => setText(e.target.value)}
        onKeyDown={(e) => { if (e.nativeEvent.isComposing) return; if (e.key === 'Enter') { e.preventDefault(); if (e.shiftKey) search.previousHit(); else search.nextHit(); } if (e.key === 'Escape') { e.preventDefault(); onClose(); } }} /></label>
      <span className="sec cnt" aria-live="polite">{!text.trim() ? '' : hitCount ? `${activeHitIndex + 1} / ${hitCount}` : none ? '없음' : '찾는 중'}</span>
      {none && other && <button type="button" className="btn" onClick={toOther}>{other.lang === 'ko' ? '번역' : '원문'}에서 찾기</button>}
      <IconButton label="이전" keys={`⇧${mod}G`} disabled={!hitCount} onClick={() => search.previousHit()}><ChevronUp /></IconButton>
      <IconButton label="다음" keys={`${mod}G`} disabled={!hitCount} onClick={() => search.nextHit()}><ChevronDown /></IconButton>
      <IconButton label="검색 닫기" keys="Esc" onClick={onClose}><X /></IconButton>
    </div>
  );
}
