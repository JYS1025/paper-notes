import { useOutline, useOutlineState } from '@embedpdf/react/outline';
import { RenderLayer } from '@embedpdf/react/render';
import { DocumentGate, DocumentScope } from '@embedpdf/react/runtime';
import { useSearch, useSearchHits, useSearchState } from '@embedpdf/react/search';
import { Stage, useStage, useStageState } from '@embedpdf/react/stage';
import { ChevronRight } from 'lucide-react';
import { useEffect, useMemo, useRef } from 'react';
import { alive, db, type Mark, type PdfFile } from '../db';
import type { Section } from '../lib/sentences';
import { ThumbsToken } from '../pdf/plugins';
import { jump, jumpToMark } from '../pdf/jump';
import { Segmented, useLive, useStored } from '../ui/kit';
import { kindName } from './NoteView';

type Tab = 'outline' | 'pages' | 'marks';
type Props = { file: PdfFile; finding: boolean; toRead: () => void; onPick: (m: Mark) => void };

/** 논문을 열었을 때의 사이드바: 목차, 쪽, 내 표시. 검색 중에는 찾은 곳을 보여 준다. */
export function PaperNav(props: Props) {
  const [tab, setTab] = useStored<Tab>('paper-nav', 'outline');
  return (
    <DocumentScope id={props.file.id}>
      <DocumentGate>
        {props.finding ? <Hits {...props} /> : <>
          <div className="navtabs"><Segmented<Tab> label="사이드바에 볼 것" value={tab} options={[{ id: 'outline', name: '목차' }, { id: 'pages', name: '쪽' }, { id: 'marks', name: '표시' }]} onChange={setTab} /></div>
          {tab === 'outline' ? <Outline {...props} /> : tab === 'pages' ? <Pages {...props} /> : <Marks {...props} />}
        </>}
      </DocumentGate>
    </DocumentScope>
  );
}

function Outline({ file, toRead }: Props) {
  const outline = useOutline(), { rows, current, status } = useOutlineState();
  const { currentPageIndex } = useStageState();
  // PDF에 목차가 없으면 본문에서 찾은 절 제목으로 대신한다
  const found = useLive(async () => (await db.texts.get(file.id))?.sections ?? [], [file.id], [] as Section[]);
  const host = useRef<HTMLDivElement>(null);
  useEffect(() => { host.current?.querySelector('[aria-current]')?.scrollIntoView({ block: 'nearest' }); }, [current?.objectNumber]);
  if (status !== 'ready' && status !== 'error' && status !== 'forbidden') return <p className="ter navmsg">목차를 읽는 중</p>;
  if (!rows.length) {
    if (!found.length) return <p className="ter navmsg">이 PDF에서 목차를 찾지 못했습니다.</p>;
    const at = found.findLastIndex((s) => s.page <= currentPageIndex);
    return (
      <div className="scroll">
        {found.map((s, i) => <button type="button" key={i} className="sr1 toc" style={{ paddingLeft: 10 + s.depth * 16 }} aria-current={i === at ? 'location' : undefined} onClick={() => { toRead(); jump({ fileId: file.id, page: s.page, y: s.y }); }}><span className="nm">{s.title}</span><span className="ct">{s.page + 1}</span></button>)}
      </div>
    );
  }
  return (
    <div className="scroll" role="tree" aria-label="목차" ref={host}>
      {rows.map(({ item, depth, hasChildren, expanded }) => {
        const here = item.ref.objectNumber === current?.objectNumber;
        return (
          <div key={item.ref.objectNumber} role="treeitem" aria-level={depth + 1} aria-expanded={hasChildren ? expanded : undefined} className="tw" style={{ paddingLeft: depth * 14 }}>
            {hasChildren ? <button type="button" className="dis" aria-expanded={expanded} aria-label={`${item.title} ${expanded ? '접기' : '펼치기'}`} onClick={() => outline.toggle(item.ref)}><ChevronRight /></button> : <span className="dis" />}
            <button type="button" className="sr1 toc" aria-current={here ? 'location' : undefined} onClick={() => { toRead(); outline.activate(item.ref); }}><span className="nm">{item.title}</span></button>
          </div>
        );
      })}
    </div>
  );
}

function Pages({ toRead }: Props) {
  const main = useStage(), thumbs = useStage(ThumbsToken), { currentPageIndex } = useStageState();
  useEffect(() => { thumbs.reveal(currentPageIndex); }, [thumbs, currentPageIndex]);
  return (
    <div className="thumbs">
      <Stage token={ThumbsToken} style={{ width: '100%', height: '100%' }} pageChrome={(page) => <span className="tl" aria-hidden>{page.pageIndex + 1}</span>}>
        {(page) => (
          <button type="button" className="th" aria-label={`${page.pageIndex + 1}쪽`} aria-current={page.pageIndex === currentPageIndex ? 'page' : undefined} onClick={() => { toRead(); main.goToPage(page.ref); }}>
            <RenderLayer thumbnail />
          </button>
        )}
      </Stage>
    </div>
  );
}

function Marks({ file, onPick }: Props) {
  const marks = useLive(async () => alive(await db.marks.where('paperId').equals(file.paperId).toArray()), [file.paperId], [] as Mark[]);
  const list = useMemo(() => [...marks].sort((a, b) => (a.lang === b.lang ? a.page - b.page || a.y - b.y : a.lang === file.lang ? -1 : 1)), [marks, file.lang]);
  if (!list.length) return <p className="ter navmsg">아직 표시한 곳이 없습니다.</p>;
  return (
    <div className="scroll">
      {list.map((m) => (
        <button type="button" key={m.id} className="mk" onClick={() => (m.fileId === file.id ? (onPick(m), jumpToMark(m)) : onPick(m))}>
          <span className="sec"><i className={`dot k-${m.kind ?? 'none'}`} />{kindName(m)}, {m.lang === file.lang ? '' : m.lang === 'ko' ? '번역 ' : '원문 '}{m.page + 1}쪽</span>
          <span className="cl2">{m.memo || m.quote || '글자가 없는 자리의 표시'}</span>
        </button>
      ))}
    </div>
  );
}

function Hits({ toRead }: Props) {
  const search = useSearch(), hits = useSearchHits(), { activeHitIndex, status, query } = useSearchState(), host = useRef<HTMLDivElement>(null);
  useEffect(() => { host.current?.querySelector('[aria-current]')?.scrollIntoView({ block: 'nearest' }); }, [activeHitIndex]);
  return (
    <>
      <h2>{query?.text ? `찾은 곳 ${hits.length}개` : '본문 검색'}</h2>
      <div className="scroll" ref={host}>
        {!hits.length && <p className="ter navmsg">{status === 'searching' ? '찾는 중' : query?.text ? '찾은 곳이 없습니다.' : '찾을 말을 입력하세요.'}</p>}
        {hits.slice(0, 400).map((h, i) => (
          <button type="button" key={`${h.pageIndex}-${h.start}`} className="mk" aria-current={i === activeHitIndex ? 'true' : undefined} onClick={() => { toRead(); search.goToHit(h); }}>
            <span className="sec">{h.pageIndex + 1}쪽</span>
            <span className="cl2">{h.snippet?.before}<b>{h.snippet?.match}</b>{h.snippet?.after}</span>
          </button>
        ))}
        {hits.length > 400 && <p className="ter navmsg">처음 400개만 보여 줍니다. 더 구체적인 말로 찾아 보세요.</p>}
      </div>
    </>
  );
}
