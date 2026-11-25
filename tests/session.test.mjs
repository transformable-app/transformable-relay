import test from 'node:test';
import assert from 'node:assert/strict';
import {phaseOf} from '../src/session.ts';
const broadcast = {sessionID: 'test', phase: 'ready', startedAt: 100, updatedAt: 700, audioFrames: 1024, videoFrames: 24};
const ready = {connected: true, prepared: true, broadcast};
test('requires connection, preparation, and system approval', () => {
  assert.equal(phaseOf({connected: false}), 'connect');
  assert.equal(phaseOf({connected: true}), 'prepare');
  assert.equal(phaseOf({connected: true, prepared: true}), 'approve');
});
test('never reports live from capture or load acknowledgment alone', () => {
  assert.equal(phaseOf({...ready, loadAcknowledged: true}), 'buffering');
  assert.equal(phaseOf({...ready, receiverState: 'playing'}), 'buffering');
  assert.equal(phaseOf({...ready, receiverState: 'playing', receiverOwnsStream: true}), 'live');
});
test('stale, failed, paused, and ended capture override receiver playback', () => {
  const playing = {...ready, receiverState: 'playing', receiverOwnsStream: true};
  assert.equal(phaseOf({...playing, stale: true}), 'failed');
  for (const phase of ['failed', 'paused', 'stopped']) assert.equal(phaseOf({...playing, broadcast: {...broadcast, phase}}), phase);
});
test('load failures require an explicit retry', () => assert.equal(phaseOf({...ready, loadError: 'Codec unsupported'}), 'failed'));
