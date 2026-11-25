import React, {useCallback, useEffect, useState} from 'react';
import {AppState, Platform, Pressable, ScrollView, StatusBar, StyleSheet, Switch, Text, View} from 'react-native';
import {SafeAreaProvider, SafeAreaView} from 'react-native-safe-area-context';
import {BroadcastPicker, CastButton, nativeAvailable, relay} from './native';
import {initialSnapshot, phaseOf, type Snapshot} from './session';

const headlines = {
  connect: ['A little screen.\nA bigger stage.', 'Connect your iPhone and TV to the same Wi-Fi. Then choose your TV.'],
  prepare: ['Connected.\nReady when you are.', 'Tap Start screen sharing to cast your screen to the connected TV.'],
  approve: ['You’re in\ncontrol.', 'Choose Start Broadcast in the iOS sheet. Casting will start automatically.'],
  starting: ['Finding\nyour rhythm.', 'Keep Relay open while screen sharing starts.'],
  buffering: ['Almost on\nthe big screen.', 'Keep Relay open until your TV starts playback.'],
  live: ['Your apps.\nOn the big screen.', 'Open an app to share its screen and available audio. You can switch between apps while the broadcast stays active.'],
  paused: ['Sharing\nis paused.', 'Stop this broadcast, then start a new one to restore the live stream.'],
  failed: ['Let’s get\nback in sync.', 'Review the message below. You can retry TV playback or start a new broadcast.'],
  stopped: ['That’s\na wrap.', 'Your broadcast has ended. Start screen sharing whenever you are ready.'],
};
const activePhases = ['starting', 'ready', 'paused'];
function RelayScreen() {
  const [snapshot, setSnapshot] = useState<Snapshot>(initialSnapshot);
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);
  const refresh = useCallback(async () => {
    if (!nativeAvailable) return;
    try { setSnapshot(await relay.getSnapshot()); }
    catch (issue) { setError(issue instanceof Error ? issue.message : String(issue)); }
  }, []);
  useEffect(() => {
    void refresh();
    const timer = setInterval(() => {
      if (AppState.currentState === 'active') void refresh();
    }, 1000);
    const subscription = AppState.addEventListener('change', state => { if (state === 'active') void refresh(); });
    return () => { clearInterval(timer); subscription.remove(); };
  }, [refresh]);
  async function act(action: () => Promise<unknown>) {
    setBusy(true); setError('');
    try { await action(); await refresh(); }
    catch (issue) { setError(issue instanceof Error ? issue.message : String(issue)); }
    finally { setBusy(false); }
  }
  const phase = phaseOf(snapshot);
  const [title, description] = headlines[phase];
  const active = !!snapshot.broadcast && activePhases.includes(snapshot.broadcast.phase) && !snapshot.stale;
  const message = error || snapshot.loadError || snapshot.broadcast?.message || (snapshot.stale ? 'The broadcast stopped responding. Stop screen sharing in Control Center, then start a new broadcast.' : '');
  const canStart = snapshot.connected && !active;
  return <SafeAreaView style={styles.safe}>
    <StatusBar barStyle="light-content" />
    <ScrollView contentContainerStyle={styles.content} keyboardShouldPersistTaps="handled">
      <View style={styles.header}>
        <View><Text style={styles.wordmark}>relay<Text style={styles.dot}>.</Text></Text><Text style={styles.eyebrow}>transformable.app</Text></View>
        <View style={styles.badge}><View style={[styles.statusDot, phase === 'live' && styles.liveDot]} /><Text style={styles.badgeText}>{phase === 'live' ? 'ON AIR' : snapshot.connected ? 'CONNECTED' : 'NOT CONNECTED'}</Text></View>
      </View>
      <Text accessibilityRole="header" style={styles.title}>{title}</Text>
      <Text style={styles.description}>{description}</Text>
      <View style={styles.signal} accessibilityLabel="iPhone screen to television over Wi-Fi">
        <View style={styles.phone}><View style={styles.notch} /><View style={styles.phoneLine} /><View style={styles.phoneBlock} /><View style={styles.phoneLine} /></View>
        <View style={styles.signalLine} /><Text style={styles.signalArrow}>→</Text><View style={styles.signalLine} />
        <View style={styles.tv}><View style={styles.tvInner}><Text style={styles.tvMark}>{phase === 'live' ? 'LIVE' : 'R'}</Text></View><View style={styles.tvStand} /></View>
      </View>
      <View style={styles.sectionTop}><Text style={styles.sectionLabel}>YOUR CONNECTION</Text><Text style={styles.mono}>01 — 03</Text></View>
      <View style={styles.card}>
        <View style={styles.row}><Text style={styles.step}>01</Text><View style={styles.rowText}><Text style={styles.cardTitle}>{snapshot.deviceName}</Text><Text style={styles.secondary}>{snapshot.connected ? 'Google Cast connected' : 'Choose your TV with the Cast button'}</Text></View>{CastButton ? <CastButton style={styles.nativeButton} /> : <Text style={styles.secondary}>iOS only</Text>}</View>
        <View style={styles.divider} />
        <View style={styles.row}><Text style={styles.step}>02</Text><View style={styles.rowText}><Text style={styles.cardTitle}>Share your screen</Text><Text style={styles.secondary}>{active ? 'Screen broadcast active' : 'Start below, then approve in the iOS sheet'}</Text></View><Text style={styles.smallStatus}>{active ? 'ON' : 'OFF'}</Text></View>
        <View style={styles.divider} />
        <View style={styles.row}><Text style={styles.step}>03</Text><View style={styles.rowText}><Text style={styles.cardTitle}>Open your media apps</Text><Text style={styles.secondary}>{phase === 'live' ? 'Switch apps to share video, music, and more' : 'Wait for the TV to play the stream'}</Text></View><Text style={styles.smallStatus}>{phase === 'live' ? 'GO ↗' : 'WAIT'}</Text></View>
      </View>
      <View style={styles.memoryCard}>
        <View style={styles.rowText}>
          <Text style={styles.cardTitle}>Low memory mode</Text>
          <Text style={styles.secondary}>{snapshot.lowMemoryMode ? '720p · Less memory, lower resolution' : '1080p · Full resolution'}</Text>
          <Text style={styles.secondary}>{active || phase === 'approve' ? 'Stop screen sharing to change this setting.' : 'Turn on if your stream exceeds its memory limit.'}</Text>
        </View>
        <Switch accessibilityLabel="Low memory mode" value={snapshot.lowMemoryMode ?? false}
          disabled={busy || !nativeAvailable || active || phase === 'approve' || snapshot.lowMemoryMode === undefined}
          onValueChange={enabled => void act(() => relay.setLowMemoryMode(enabled))}
          trackColor={{false: colors.line, true: colors.lime}} thumbColor={colors.cream} />
      </View>
      {!nativeAvailable && <Text style={styles.error}>Relay requires a physical iPhone to connect and share your screen.</Text>}
      {!!message && <View accessibilityRole="alert" style={styles.errorBox}><Text style={styles.error}>{message}</Text></View>}
      {canStart && <Pressable accessibilityRole="button" accessibilityLabel="Start screen sharing" disabled={busy || !nativeAvailable} onPress={() => void act(relay.start)} style={[styles.primary, busy && styles.disabled]}><Text style={styles.primaryText}>{busy ? 'Please wait…' : 'Start screen sharing'}</Text>{BroadcastPicker && <BroadcastPicker pointerEvents="none" accessible={false} style={styles.broadcastButton} />}</Pressable>}
      {snapshot.connected && <Text accessibilityLiveRegion="polite" style={styles.sharingHint}>{phase === 'live' ? 'You’re casting. Browse to other apps to share their screen and available audio on your TV.' : active ? 'Casting is starting automatically. Once ON AIR appears, browse to other apps to share them on your TV.' : 'Approve Start Broadcast in the iOS sheet. Once ON AIR appears, browse to other apps to share them on your TV.'}</Text>}
      {snapshot.broadcast?.phase === 'ready' && phase !== 'live' && <Pressable accessibilityRole="button" disabled={busy || !snapshot.connected || !!snapshot.stale} onPress={() => void act(relay.reload)} style={styles.secondaryButton}><Text style={styles.secondaryButtonText}>Retry TV playback</Text></Pressable>}
      {snapshot.receiverOwnsStream && active && <Pressable accessibilityRole="button" disabled={busy || !snapshot.connected} onPress={() => void act(relay.catchUp)} style={styles.secondaryButton}><Text style={styles.secondaryButtonText}>Catch up to live</Text></Pressable>}
      {(active || phase === 'approve') && <Pressable accessibilityRole="button" disabled={busy} onPress={() => void act(relay.stop)} style={styles.secondaryButton}><Text style={styles.stopText}>Stop screen sharing</Text></Pressable>}
      <Text style={styles.privacy}>Everything visible on your screen is shared. App audio is included when available. Microphone audio is excluded. Use Do Not Disturb to hide notifications.</Text>
      <Text style={styles.footer}>LOCAL WI-FI · SCREEN SHARING · open source</Text>
    </ScrollView>
  </SafeAreaView>;
}
export default function App() { return <SafeAreaProvider><RelayScreen /></SafeAreaProvider>; }
const colors = {bg: '#111713', card: '#1C241E', line: '#344037', cream: '#F1F0DF', muted: '#9DAA9F', lime: '#D4F76B'};
const mono = Platform.select({ios: 'Menlo', default: 'monospace'});
const styles = StyleSheet.create({
  safe: {flex: 1, backgroundColor: colors.bg}, content: {padding: 24, paddingBottom: 44, maxWidth: 640, width: '100%', alignSelf: 'center'},
  header: {flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center', marginBottom: 46},
  wordmark: {fontFamily: 'Georgia', fontSize: 38, letterSpacing: -2, color: colors.cream}, dot: {color: colors.lime},
  eyebrow: {fontFamily: mono, fontSize: 8, letterSpacing: 1, color: colors.muted, marginTop: 6},
  badge: {flexDirection: 'row', gap: 7, alignItems: 'center', borderWidth: 1, borderColor: colors.line, borderRadius: 20, padding: 9},
  badgeText: {fontFamily: mono, fontSize: 9, color: colors.cream}, statusDot: {width: 6, height: 6, borderRadius: 3, backgroundColor: colors.muted}, liveDot: {backgroundColor: colors.lime},
  title: {fontFamily: 'Georgia', fontSize: 46, lineHeight: 50, letterSpacing: -2, color: colors.cream},
  description: {color: colors.muted, fontSize: 15, lineHeight: 23, marginTop: 18, maxWidth: 410},
  signal: {height: 164, flexDirection: 'row', alignItems: 'center', justifyContent: 'center', gap: 12},
  phone: {width: 46, height: 85, borderRadius: 9, borderWidth: 1.5, borderColor: colors.lime, padding: 5, gap: 6}, notch: {height: 3, width: 17, borderRadius: 3, alignSelf: 'center', backgroundColor: colors.lime},
  phoneLine: {height: 3, backgroundColor: colors.line, width: 26}, phoneBlock: {height: 38, backgroundColor: '#4D6033', borderRadius: 2},
  signalLine: {height: 1, width: 20, backgroundColor: colors.line}, signalArrow: {color: colors.lime, fontSize: 24},
  tv: {width: 119, height: 76, borderWidth: 1.5, borderColor: colors.lime, borderRadius: 5, padding: 5}, tvInner: {flex: 1, backgroundColor: '#273323', alignItems: 'center', justifyContent: 'center'}, tvMark: {fontFamily: 'Georgia', fontSize: 24, color: colors.lime}, tvStand: {width: 30, height: 2, backgroundColor: colors.lime, position: 'absolute', bottom: -8, alignSelf: 'center'},
  sectionTop: {flexDirection: 'row', justifyContent: 'space-between', marginBottom: 14}, sectionLabel: {fontFamily: mono, fontSize: 10, letterSpacing: 1.4, color: colors.muted}, mono: {fontFamily: mono, fontSize: 10, color: colors.muted},
  card: {backgroundColor: colors.card, borderWidth: 1, borderColor: colors.line, borderRadius: 16, paddingHorizontal: 16},
  memoryCard: {flexDirection: 'row', alignItems: 'center', gap: 12, backgroundColor: colors.card, borderWidth: 1, borderColor: colors.line, borderRadius: 16, padding: 16, marginTop: 14},
  row: {flexDirection: 'row', alignItems: 'center', minHeight: 92, gap: 12}, step: {fontFamily: mono, fontSize: 11, color: colors.lime}, rowText: {flex: 1}, cardTitle: {fontSize: 15, fontWeight: '600', color: colors.cream, marginBottom: 5}, secondary: {fontSize: 12, color: colors.muted, lineHeight: 18}, divider: {height: 1, backgroundColor: colors.line},
  nativeButton: {width: 56, height: 56}, broadcastButton: {width: 36, height: 36, position: 'absolute', right: 10}, sharingHint: {fontSize: 12, lineHeight: 18, color: colors.muted, marginTop: 12}, smallStatus: {fontFamily: mono, fontSize: 10, color: colors.lime},
  primary: {marginTop: 18, backgroundColor: colors.lime, borderRadius: 12, minHeight: 56, justifyContent: 'center', alignItems: 'center', padding: 14}, primaryText: {fontSize: 15, fontWeight: '700', color: colors.bg}, disabled: {opacity: 0.5},
  secondaryButton: {paddingVertical: 16, alignItems: 'center'}, secondaryButtonText: {color: colors.lime, fontWeight: '600', fontSize: 13}, stopText: {color: '#F6B6A6', fontSize: 13},
  privacy: {fontSize: 11, lineHeight: 17, color: colors.muted, marginTop: 16}, errorBox: {padding: 14, backgroundColor: '#392B24', borderRadius: 10, marginTop: 16}, error: {color: '#FFD0BA', lineHeight: 21, fontSize: 13},
  footer: {fontFamily: mono, fontSize: 8, letterSpacing: 1.2, textAlign: 'center', color: colors.muted, marginTop: 28},
});
