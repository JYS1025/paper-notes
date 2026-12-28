import { annotationPlugin } from '@embedpdf/react/annotation';
import { historyPlugin } from '@embedpdf/react/history';
import { interactionPlugin } from '@embedpdf/react/interaction';
import { linkPlugin } from '@embedpdf/react/link';
import { outlinePlugin } from '@embedpdf/react/outline';
import { renderPlugin } from '@embedpdf/react/render';
import { createCapabilityToken } from '@embedpdf/react/runtime';
import { searchPlugin } from '@embedpdf/react/search';
import { selectionPlugin } from '@embedpdf/react/selection';
import { stagePlugin, type StageCapability } from '@embedpdf/react/stage';
import { KINDS } from '../lib/kinds';

/** 사이드바의 쪽 그림은 같은 문서를 보는 두 번째 화면이다. 보이는 쪽만 그린다. */
export const ThumbsToken = createCapabilityToken<StageCapability>('stage-thumbs');

export const plugins = [
  stagePlugin({ zoom: { mode: 'fit-width' }, maxZoom: 6, padding: { top: 76, right: 16, bottom: 90, left: 16 } }),
  stagePlugin({ id: 'stage-thumbs', token: ThumbsToken, interaction: false, zoomGestures: false, zoom: { pageWidth: 128 }, gap: { px: 10 }, padding: { top: 8, right: 8, bottom: 16, left: 8 }, pageFrame: { bottom: 22 } }),
  renderPlugin(), interactionPlugin(), selectionPlugin(), historyPlugin(), linkPlugin(), outlinePlugin(), searchPlugin({ reveal: { align: { y: 0.35 }, behavior: 'instant' } }),
  annotationPlugin({
    afterCreate: { select: false, tool: 'stay' },
    tools: [
      ...KINDS.map((k) => ({ id: `hl-${k.id}`, extends: 'highlight' as const, defaults: { color: k.color, opacity: 1 } })),
      { id: 'ink', defaults: { color: '#d70015', strokeWidth: 1.8 } },
      { id: 'underline', defaults: { color: '#d70015' } },
      { id: 'note', defaults: { color: '#ffd60a' }, afterCreate: { select: true, tool: 'default' } },
    ],
  }),
];
