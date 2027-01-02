import 'verdicts.dart';

/// The agent tidies up what it has made, without a question and above all
/// without a wrong one.
void main() {
  expectVerdicts('its own files need no question', {
    'rm /workspace/build/out.txt': 'fine',
    'rm -f /workspace/a.txt /workspace/b.txt': 'fine',
    'rm /tmp/page.html': 'fine',
    'rm -rf /tmp/build': 'fine',
    'rm -rf /tmp/build/*': 'fine',
    r'D=/tmp/build; rm -rf "$D"; mkdir "$D"': 'fine',
    r'D=/tmp/build; export D; rm -rf "$D"': 'fine',
    r'n=0; a && n=1; echo $n; rm -rf /tmp/build': 'fine',
    'rm *.log': 'fine',
    'cd build && rm *.o': 'fine',
    'cd /tmp/x && rm a.txt': 'fine',
    'cd ~/notes && rm old.txt': 'fine',
    r'T=$(mktemp -d); cp a "$T"; rm "$T"/a': 'fine',
    'crontab -l': 'fine',
    'crontab -l | grep backup': 'fine',
  });

  expectVerdicts('what is not surely its own does', {
    'cd /etc && rm hosts': 'delete-outside',
    'rm ../other/x': 'delete-outside',
    'ln -s /workspace /tmp/w && rm -rf /tmp/w/notes': 'recursive-delete',
    'crontab -ulena jobs.txt': 'crontab',
    'crontab -lr': 'crontab',
    'crontab -r': 'crontab',
    'crontab -': 'crontab',
    'rm /workspace/*': 'delete-outside',
    'rm /tmp/../etc/hosts': 'delete-outside',
    'rm /tmp/*': 'delete-outside',
    r'rm /tmp/$X': 'delete-outside',
    'rm -rf /workspace/notes': 'recursive-delete',
    'rm -rf /tmp/a notes': 'recursive-delete',
    r'rm -rf /tmp/$X': 'recursive-delete',
    r'D=build; [ -d /tmp/b ] && D=/tmp/b; rm -rf $D': 'recursive-delete',
    r'D=/etc/x; if a; then D=/tmp/b; fi; rm $D': 'delete-outside',
    r'D=$(pwd)/b; a && D=/tmp/b; rm -rf "$D"': 'recursive-delete',
    r'D=build; a && D=/tmp/b; bash -c "rm -rf $D"': 'recursive-delete',
    r'D=build; a && D=/tmp/b; echo "rm -rf $D" | sh': 'recursive-delete',
    'D=build; a && D=/tmp/b; sh <<E\nrm -rf \$D\nE': 'recursive-delete',
    r'D=build; a && D=/tmp/b; rm -rf $D $(ls /tmp/x)': 'recursive-delete',
    r'D=/tmp/b; while read D; do rm -rf $D; done < list': 'recursive-delete',
    r'D=/tmp/b; declare -x D=/workspace; rm -rf $D': 'recursive-delete',
    r'for d in /tmp/b /workspace/build; do rm -rf $d; done': 'recursive-delete',
    r'for d in /tmp/b build; do rm -rf $d; done': 'recursive-delete',
    'rm -rf /tmp': 'recursive-delete',
    'rm /etc/hosts': 'delete-outside',
    'rm /var/tmp/x': 'delete-outside',
    "echo '* * * * * x' | crontab -": 'crontab',
    'crontab jobs.txt': 'crontab',
  });
}
