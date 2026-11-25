export type Broadcast = {
  sessionID: string;
  phase: 'prepared' | 'starting' | 'ready' | 'paused' | 'stopped' | 'failed';
  startedAt: number;
  updatedAt: number;
  segments: number;
  videoFrames: number;
  audioFrames: number;
  droppedFrames: number;
  audioRecoveries?: number;
  repeatedFrames?: number;
  latestSegmentDuration?: number;
  playlistTargetDuration?: number;
  lastSegmentAt?: number;
  playlistRequests: number;
  segmentRequests: number;
  lastServedAt: number;
  message: string;
};
export type Snapshot = {
  connected: boolean;
  deviceName: string;
  lowMemoryMode?: boolean;
  prepared?: boolean;
  sessionID?: string;
  broadcast?: Broadcast;
  stale?: boolean;
  loadError?: string;
  loadAcknowledged?: boolean;
  receiverState?: string;
  receiverOwnsStream?: boolean;
  receiverBehindLiveSeconds?: number;
  streamHost?: string;
};
export type Phase = 'connect' | 'prepare' | 'approve' | 'starting' | 'buffering' | 'live' | 'paused' | 'failed' | 'stopped';
export const initialSnapshot: Snapshot = {connected: false, deviceName: 'No TV connected'};
export function phaseOf(state: Snapshot): Phase {
  if (state.stale || state.broadcast?.phase === 'failed') return 'failed';
  if (state.broadcast?.phase === 'stopped') return 'stopped';
  if (!state.connected) return 'connect';
  if (!state.prepared) return 'prepare';
  if (state.broadcast?.phase === 'paused') return 'paused';
  if (state.broadcast?.phase === 'starting') return 'starting';
  if (state.broadcast?.phase === 'ready') {
    if (state.loadError) return 'failed';
    return state.receiverOwnsStream && state.receiverState === 'playing' ? 'live' : 'buffering';
  }
  return 'approve';
}
