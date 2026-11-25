import {NativeModules, Platform, requireNativeComponent, type ViewProps} from 'react-native';
import type {Snapshot} from './session';

type RelayModule = {
  getSnapshot(): Promise<Snapshot>;
  setLowMemoryMode(enabled: boolean): Promise<void>;
  start(): Promise<void>;
  stop(): Promise<void>;
  reload(): Promise<void>;
  catchUp(): Promise<void>;
};
const native = NativeModules.RelayBridge as RelayModule | undefined;
const unavailable = () => Promise.reject(new Error('Install the native iOS build. Relay requires its broadcast extension and Google Cast SDK.'));
export const relay: RelayModule = native ?? {getSnapshot: unavailable, setLowMemoryMode: unavailable, start: unavailable, stop: unavailable, reload: unavailable, catchUp: unavailable};
export const nativeAvailable = Platform.OS === 'ios' && !!native;
export const CastButton = nativeAvailable ? requireNativeComponent<ViewProps>('RelayCastButton') : null;
export const BroadcastPicker = nativeAvailable ? requireNativeComponent<ViewProps>('RelayBroadcastPicker') : null;
