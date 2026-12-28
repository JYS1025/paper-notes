import { db } from './db';
import { pieces } from './lib/sentences';
import * as edit from './pdf/edit';
import { handleOf } from './pdf/engine';
import * as geometry from './pdf/geometry';
import { jump } from './pdf/jump';
import * as sync from './sync/sync';

/** 브라우저 시험에서 앱과 같은 모듈을 쓰려고 연다. 개발 모드에서만 불러온다. */
Object.assign(window, { app: { db, pieces, edit, handleOf, geometry, jump, sync } });
