/// Reads texts as an emulator with Android 16 writes them.
library;

import 'package:flutter_test/flutter_test.dart';

import 'quiet_readings.dart';

const _before = '''
4711 (rclaw.flutterclaw) S 345 345 0 0 -1 4211008 51234 0 12 0 212 88 0 0 10 -10 61 0 112233 1
read_bytes: 4096
write_bytes: 81920
cancelled_write_bytes: 0
Name:	1.ui
voluntary_ctxt_switches:	400
nonvoluntary_ctxt_switches:	12
Name:	DartWorker
voluntary_ctxt_switches:	30
Name:	DartWorker
voluntary_ctxt_switches:	20
''';

const _after = '''
4711 (rclaw.flutterclaw) S 345 345 0 0 -1 4211008 51234 0 12 0 214 89 0 0 10 -10 61 0 112233 1
4799 (sh) S 4711 345 0 0 -1 4211008 51234 0 12 0 1 0 0 0 10 -10 61 0 112233 1
write_bytes: 90112
Name:	1.ui
voluntary_ctxt_switches:	403
Name:	DartWorker
voluntary_ctxt_switches:	50
Name:	sh
voluntary_ctxt_switches:	2
''';

void main() {
  test('what the app did between two looks', () {
    final effort = Effort.read(_after).since(Effort.read(_before));
    expect(effort.processor, const Duration(milliseconds: 40));
    expect(effort.written, 8192);
    expect(effort.wakeUps, {'1.ui': 3, 'sh': 2});
    expect(effort.allWakeUps, 5);
  });

  test('what the battery statistics say of this app and of no other', () {
    final burden = Burden.read('''
9,0,i,vers,36,220,BP22,BP22
9,10234,l,nt,0,0,1200,900,0,0,7,5,0,0,0,0,0,0,0,0,0,0
9,10234,l,wl,flutterclaw:turn,0,f,0,0,0,0,1500,p,2,0,1200,1500,0,bp,0,0,0,0,0,w,0,0,0,0
9,10234,l,wl,*alarm*,0,f,0,0,0,0,0,p,1,0,0,0,0,bp,0,0,0,0,0,w,0,0,0,0
9,10234,l,wua,*walarm*:wake,1
9,10234,l,jb,ai.flutterclaw.flutterclaw/.WakeJob,12,3,12,3
9,1000,l,wl,somebody else,0,f,0,0,0,0,99999,p,2,0,0,0,0,bp,0,0,0,0,0,w,0,0,0,0
''', 10234);
    expect(burden.awake, const Duration(milliseconds: 1500));
    expect(burden.locks, ['flutterclaw:turn (1500 ms)']);
    expect(burden.alarms, 1);
    expect(burden.jobs, 3);
    expect(burden.packets, 12);
  });

  test('the pictures of its layers, and not those of the whole screen', () {
    const text = '''
SurfaceFlinger TimeStats:
statsStart = 1782620000
statsEnd = 1782620120
totalFrames = 340
layer stats:
displayRefreshRate = 60
uid = 10234
layerName = SurfaceView[ai.flutterclaw.flutterclaw/MainActivity](BLAST)#99
totalFrames = 7
droppedFrames = 0
displayRefreshRate = 60
uid = 1000
layerName = StatusBar#77
totalFrames = 300
''';
    expect(readFrames(text, 10234), 7);
    expect(readFrames(text, 10001), 0);
    expect(readFrames('Can’t find service: SurfaceFlinger', 10234), isNull);
  });

  test('its memory by parts', () {
    expect(
      readMemory('''
 App Summary
                       Pss(KB)                        Rss(KB)
           Java Heap:     9876                          20000
         Native Heap:    45678                          50000
                Code:    30000                          90000
               Stack:     1200                           1300
            Graphics:    22222                          22222
       Private Other:     4000
              System:     8000

           TOTAL PSS:   120976            TOTAL RSS:   183522      TOTAL SWAP PSS:        0
'''),
      {
        'Total': 120976,
        'Native heap': 45678,
        'Java heap': 9876,
        'Code': 30000,
        'Graphics': 22222,
        'Stacks': 1200,
        'Other': 4000,
      },
    );
  });

  test('only a cold start counts', () {
    const text = '''
Starting: Intent { cmp=ai.flutterclaw.flutterclaw/.MainActivity }
Status: ok
LaunchState: COLD
Activity: ai.flutterclaw.flutterclaw/.MainActivity
TotalTime: 912
WaitTime: 915
Complete
''';
    expect(readStart(text), const Duration(milliseconds: 912));
    expect(readStart(text.replaceFirst('COLD', 'HOT')), isNull);
  });
}
