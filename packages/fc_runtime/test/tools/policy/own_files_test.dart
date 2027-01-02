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
    'rm -rf /tmp': 'recursive-delete',
    'rm /etc/hosts': 'delete-outside',
    'rm /var/tmp/x': 'delete-outside',
    "echo '* * * * * x' | crontab -": 'crontab',
    'crontab jobs.txt': 'crontab',
  });
}
