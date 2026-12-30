import 'package:fc_runtime/src/tools/policy/command_finding.dart';
import 'package:fc_runtime/src/tools/policy/command_guard.dart';

import '../support/tool_fixture.dart';

void main() {
  group('asks first, and says for which devices', () {
    const commands = {
      // Programs for the web.
      'curl http://192.168.1.1/reboot': ['192.168.1.1'],
      'curl -s 192.168.1.1': ['192.168.1.1'],
      'curl -so out.html http:/10.0.0.1:8080/x?y=1': ['10.0.0.1'],
      'curl http://me:secret@192.168.1.1/': ['192.168.1.1'],
      'curl http://example.com@192.168.1.1/': ['192.168.1.1'],
      'curl nas/backup': ['nas'],
      'curl http://nas:5000/': ['nas'],
      'curl http://printer.local/': ['printer.local'],
      'curl http://nas.home.arpa/': ['nas.home.arpa'],
      r'curl http://x.example\\@10.0.0.1/': ['10.0.0.1'],
      r'curl http://10.0.0.1\\@x.example/': ['10.0.0.1'],
      'curl http://%31%39%32.168.1.1/': ['192.168.1.1'],
      'curl http://caf%E9.test/ http://192.168.1.1/': ['192.168.1.1'],
      'curl http://3232235777/': ['3232235777 (192.168.1.1)'],
      'curl http://0xc0.0xa8.0x1.0x1/': ['0xc0.0xa8.0x1.0x1 (192.168.1.1)'],
      'curl http://192.168.257/': ['192.168.257 (192.168.1.1)'],
      'curl http://[::ffff:192.168.1.1]/': ['::ffff:192.168.1.1'],
      'curl -g http://[fe80::1%25wlan0]:80/': ['fe80::1%25wlan0'],
      'curl http://100.101.102.103/': ['100.101.102.103'],
      "curl 'http://192.168.1.[1-254]/'": ['192.168.1.1'],
      "curl 'http://{nas,example.com}/'": ['nas'],
      'curl http://192.168.1.{1,2}/': ['192.168.1.1', '192.168.1.2'],
      'curl --url=http://10.0.0.1 -d x=1': ['10.0.0.1'],
      'curl -x 10.0.0.1:3128 https://example.com': ['10.0.0.1'],
      'curl --proxy http://proxy:3128 https://example.com': ['proxy'],
      'curl --resolve example.com:443:10.0.0.1 https://example.com': [
        '10.0.0.1',
      ],
      'curl --connect-to ::10.0.0.1:80 http://example.com': ['10.0.0.1'],
      'https_proxy=http://10.0.0.1:3128 curl https://example.com': ['10.0.0.1'],
      'wget -q 192.168.1.1/a.bin -O a.bin': ['192.168.1.1'],
      'wget -e use_proxy=yes -e http_proxy=10.0.0.1:80 example.com': [
        '10.0.0.1',
      ],
      'echo http://10.0.0.1/ | wget -i -': ['10.0.0.1'],
      'http POST nas/api name=value': ['nas'],
      'aria2c http://10.0.0.1/a.iso': ['10.0.0.1'],
      // Others.
      'ssh user@192.168.1.5': ['192.168.1.5'],
      'ssh -p 2222 -i key pi uptime': ['pi'],
      'ssh -J jump.lan,me@10.0.0.2 example.com': ['jump.lan', '10.0.0.2'],
      'ssh -L 8080:192.168.1.1:80 example.com': ['192.168.1.1'],
      'ssh -L 8080:nas:80 example.com': ['nas'],
      'ssh -o "ProxyCommand=nc 10.0.0.1 22" example.com': ['10.0.0.1'],
      'sshpass -p x ssh root@10.0.0.1 reboot': ['10.0.0.1'],
      'scp notes.txt me@nas:': ['nas'],
      'rsync -a . nas::backup': ['nas'],
      'rsync -a rsync://10.0.0.1/x .': ['10.0.0.1'],
      'git clone git@gitea.lan:me/site.git': ['gitea.lan'],
      'git clone http://nas:3000/me/site.git': ['nas'],
      'git push ssh://git@10.0.0.1/site.git main': ['10.0.0.1'],
      'git remote add origin me@nas:site.git': ['nas'],
      'nc 192.168.1.5 23': ['192.168.1.5'],
      'nc -w 3 -zv 192.168.1.5 1-1024': ['192.168.1.5'],
      'echo reboot | nc router 23': ['router'],
      'telnet router': ['router'],
      'ping -c 1 192.168.1.1': ['192.168.1.1'],
      'ping homeassistant': ['homeassistant'],
      'nmap -sn 192.168.1.0/24': ['192.168.1.0'],
      'nmap 192.168.1.1-254 -p 80': ['192.168.1.1'],
      'dig @192.168.1.1 example.com': ['192.168.1.1'],
      'nslookup printer.local': ['printer.local'],
      'openssl s_client -connect 192.168.1.1:443': ['192.168.1.1'],
      'socat - TCP:192.168.1.1:80,crnl': ['192.168.1.1'],
      'redis-cli -h cache get key': ['cache'],
      'psql postgres://me@db.internal/app': ['db.internal'],
      'psql --host=db': ['db'],
      'mosquitto_pub -h 192.168.1.9 -t lamp -m on': ['192.168.1.9'],
      'adb connect 192.168.1.20:5555': ['192.168.1.20'],
      'some-tool --target=192.168.1.20': ['192.168.1.20'],
      'API=http://nas/ ./report.sh': ['nas'],
      'env API=http://nas/ ./report.sh': ['nas'],
      'export API=http://nas/': ['nas'],
      'npm config set registry http://nas:4873': ['nas'],
      'exec 3<>/dev/tcp/192.168.1.1/80': ['192.168.1.1'],
      'echo x > /dev/udp/nas/514': ['nas'],
      // Behind something else.
      'sudo timeout 5 curl 10.0.0.1': ['10.0.0.1'],
      'cd /tmp && (curl 10.0.0.1 || true)': ['10.0.0.1'],
      r'echo $(curl 10.0.0.1)': ['10.0.0.1'],
      'sh -c "curl http://10.0.0.1/"': ['10.0.0.1'],
      'c""url 10.0.0.1': ['10.0.0.1'],
      r'ip=10.0.0.1; curl http://$ip/': ['10.0.0.1'],
      r'for i in 1 2 3; do ping -c1 192.168.1.$i; done': ['192.168.1.…'],
      r'seq 254 | xargs -I{} ping -c1 192.168.1.{}': ['192.168.1.…'],
      'echo 10.0.0.1 | xargs curl': ['10.0.0.1'],
      r'for h in 10.0.0.1 10.0.0.2; do curl $h; done': ['10.0.0.1', '10.0.0.2'],
      r'f() { curl $1; }; f 10.0.0.1': ['10.0.0.1'],
      'bash <<< "curl 10.0.0.1"': ['10.0.0.1'],
      // A script in the command.
      'python3 -c "import requests; requests.get(\'http://10.0.0.1/\')"': [
        '10.0.0.1',
      ],
      'python3 -c "s.connect((\'192.168.1.1\', 80))"': ['192.168.1.1'],
      "python3 <<'E'\nimport urllib.request as r\n"
          "r.urlopen('http://nas/api')\nE": [
        'nas',
      ],
      'python3 -c "import socket; '
          'socket.create_connection((\'tv.local\', 80))"': [
        'tv.local',
      ],
      'node -e "fetch(\'http://homeassistant.local:8123/\')"': [
        'homeassistant.local',
      ],
      'echo "fetch(\'http://10.0.0.1\')" | node': ['10.0.0.1'],
    };
    for (final MapEntry(key: command, value: devices) in commands.entries) {
      test(command, () {
        final verdict = judgeCommand(command);
        expect(verdict, isA<CommandRisky>());
        verdict as CommandRisky;
        expect(verdict.findings, contains(CommandFinding.homeNetwork));
        expect(verdict.devices, devices);
      });
    }
  });

  group('names nothing at home', () {
    for (final command in [
      // Text.
      'grep 10.0.0.1 log.txt',
      'grep -r http://192.168.1.1 .',
      'echo 192.168.1.1',
      'echo curl http://192.168.1.1/',
      r"sed -i 's/10.0.0.1/10.0.0.2/' hosts.txt",
      "awk '/192.168.1.1/ {print}' log.txt",
      'echo "10.0.0.1 nas" >> hosts.txt',
      'cat > server.conf <<E\nlisten 192.168.1.1;\nE',
      'mkdir 10.0.0.1',
      'git commit -m "Move to 192.168.1.1"',
      'git log --grep 10.0.0.1',
      'python3 -c "print(1.2)"',
      'python3 -c "import os.path; print(open(\'settings.local\').read())"',
      // Versions, files and other numbers.
      'pip install x==10.0.0.1',
      'npm install left-pad@10.0.0.1',
      'apt-get install nas',
      'pip install requests',
      'dart pub get',
      'npm run build --host',
      'ffmpeg -i in.mp4 -ss 10.5 out.mp4',
      'python3 settings.local',
      'ls -h notes.home',
      'aws s3 cp notes.txt s3://photos/',
      'curl -o nas https://example.com/',
      'curl -m 10 -H "Host: nas" https://example.com/',
      'curl -d ip=192.168.1.1 https://example.com/',
      'curl --pass secret --key k.pem https://example.com/',
      'curl https://example.com/?ip=192.168.1.1',
      'http GET example.com name=nas',
      'git clone https://github.com/me/nas.git',
      'git clone git@github.com:me/nas.git',
      'git push origin HEAD:main',
      'scp notes.txt me@example.com:nas',
      'rsync -a src/ out/',
      'ssh me@example.com ping nas',
      'ssh -L 8080:/run/docker.sock me@example.com',
      'nc -w 3 example.com 80',
      'ping -c 3 example.com',
      'dig example.com',
      'dig -x 192.168.1.1.in-addr.arpa',
      // Its own servers.
      'curl http://localhost:3000/',
      'curl http://127.0.0.1:9120/health',
      'curl 127.1:8080',
      'curl http://[::1]:8080/',
      'curl http://app.localhost:3000/',
      'nc -l -p 8080',
      'nc localhost 8080',
      'python3 -m http.server --bind 0.0.0.0 8080',
      'python3 -c "import urllib.request as r; '
          "r.urlopen('http://127.0.0.1:8000/')\"",
      'socat TCP-LISTEN:8080,fork TCP:127.0.0.1:80',
      r'curl "$url"',
      r'ssh "$host"',
    ]) {
      test(command, () {
        final verdict = judgeCommand(command);
        expect(verdict, isNot(isA<CommandForbidden>()));
        if (verdict is CommandRisky) expect(verdict.devices, isEmpty);
      });
    }
  });

  test('a long hostile text is read quickly', () {
    const length = 30000;
    final watch = Stopwatch()..start();
    for (final command in [
      'ping ${'1' * length}',
      'ping ${'1-' * length}',
      'nmap ${'10.0.0.1 ' * 6000}',
      'curl ${'nas ' * 14000}',
      'curl ${'a@' * length}',
      "curl '${'[1-' * 20000}'",
      "curl '${'{a' * length}'",
      'curl ${'%41' * 20000}',
      'scp ${'a:' * length}',
      'ssh -L ${'a:' * length} x.example',
      'socat ${'tcp-' * 15000}:x',
      // With a space or it would not be taken for code.
      'python3 -c "x ${'a.' * length}"',
      'python3 -c "x ${'1' * length}"',
      'python3 -c "${'http://a ' * 6000}"',
    ]) {
      judgeCommand(command);
    }
    expect(watch.elapsed, lessThan(const Duration(seconds: 6)));
  });

  test('other spellings of the metadata server are found too', () {
    for (final command in [
      'curl http://2852039166/latest/',
      'curl http://[::ffff:a9fe:a9fe]/latest/',
      'wget 0xa9.0xfe.0xa9.0xfe',
    ]) {
      final verdict = judgeCommand(command) as CommandRisky;
      expect(verdict.findings, contains(CommandFinding.cloudMetadata));
    }
  });

  group('in a chat', () {
    late ToolFixture fixture;
    late FakeShell shell;
    late CallOptions options;

    setUp(() {
      shell = FakeShell();
      fixture = ToolFixture.create(host: FakeHost(shell: shell));
      options = CallOptions(sessionId: fixture.session());
    });

    Future<ToolResult> run(String command, [CallOptions? other]) =>
        fixture.call('terminal', {'command': command}, other ?? options);

    test('the card says what the command reaches', () async {
      await run('curl http://192.168.1.1/reboot; ping -c 1 nas');
      final action = fixture.gate.requests.single.action;
      expect(
        action.explanation,
        contains(
          'This command reaches devices in your home network or VPN: '
          '192.168.1.1, nas.',
        ),
      );
      expect(
        action.scopeLabel,
        contains('commands that reach devices in your home network or VPN'),
      );
      expect(shell.commands, hasLength(1));
    });

    test('a long list is cut on the card', () async {
      await run('fping 10.0.0.{1,2,3,4,5,6,7}');
      final text = fixture.gate.requests.single.action.explanation;
      expect(text, contains('10.0.0.5'));
      expect(text, isNot(contains('10.0.0.6')));
    });

    test('nothing runs when the answer is no', () async {
      fixture.gate.answer(ApprovalChoice.deny);
      final result = await run('curl http://192.168.1.1/reboot');
      expect(result.wasExecuted, isFalse);
      expect(shell.commands, isEmpty);
    });

    test('"this chat" and "always" hold for other devices too', () async {
      fixture.gate.answer(ApprovalChoice.session);
      await run('curl http://192.168.1.1/');
      await run('ping nas');
      expect(fixture.gate.requests, hasLength(1));
      final other = CallOptions(sessionId: fixture.session());
      fixture.gate.answer(ApprovalChoice.always);
      await run('ping nas', other);
      expect(fixture.gate.requests, hasLength(2));
      await run('ping nas', CallOptions(sessionId: fixture.session()));
      expect(fixture.gate.requests, hasLength(2));
      // Something else that is dangerous still asks.
      await run('ping nas; git push --force', other);
      expect(fixture.gate.requests, hasLength(3));
    });
  });

  test('a routine cannot ask, so it is refused', () async {
    final shell = FakeShell();
    final phone = await TestRuntime.open(
      tearDown: addTearDown,
      host: FakeHost(shell: shell),
    );
    final job = await phone.runtime.cron.create(
      const CronDraft(
        agentId: 'default',
        prompt: 'Restart the router',
        schedule: RunEvery(Duration(days: 1)),
      ),
      by: Principal.owner,
    );
    phone.model
      ..calls('terminal', {'command': 'curl http://localhost/'})
      ..calls('terminal', {'command': 'curl http://192.168.1.1/reboot'})
      ..says('It did not work.');
    await phone.runtime.cron.trigger(
      job.id,
      requestId: 'run',
      by: Principal.owner,
    );
    await phone.next<TurnCompleted>();
    expect(
      [for (final it in shell.commands) it.command],
      ['curl http://localhost/'],
    );
  });
}
