"""sign-android.sh against a fake apksigner: the versions of the build tools name the signer in different ways."""

import os
import subprocess
import tempfile
import unittest

SCRIPT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "sign-android.sh")

# "sign" copies the file and keeps the certificate of the key beside it. "verify" prints that one.
APKSIGNER = r"""#!/usr/bin/env bash
set -euo pipefail
if [ "$1" = sign ]; then
  while [ $# -gt 0 ]; do
    case $1 in --ks) ks=$2 ;; --ks-key-alias) alias=$2 ;; --in) in=$2 ;; --out) out=$2 ;; esac
    shift
  done
  cp "$in" "$out"
  keytool -exportcert -keystore "$ks" -storepass:env STORE_PASSWORD -alias "$alias" |
    openssl dgst -sha256 -r | cut -d' ' -f1 > "$out.cert"
else
  digest=$(cat "${!#}.cert")
  [ -z "${OTHER:-}" ] || digest=$OTHER
  echo "$PREFIX certificate DN: CN=Rehearsal"
  echo "$PREFIX certificate SHA-256 digest: $digest"
  echo "Source Stamp Signer certificate SHA-256 digest: 0000"
fi
"""


class SignTest(unittest.TestCase):
    def sign(self, prefix, other=""):
        with tempfile.TemporaryDirectory() as work:
            tools = os.path.join(work, "sdk", "build-tools", "1.0.0")
            built = os.path.join(work, "built")
            os.makedirs(tools)
            os.makedirs(built)
            apksigner = os.path.join(tools, "apksigner")
            with open(apksigner, "w") as file:
                file.write(APKSIGNER)
            os.chmod(apksigner, 0o755)
            with open(os.path.join(built, "app-debug-signed.apk"), "w") as file:
                file.write("app")
            environment = dict(os.environ, ANDROID_HOME=os.path.join(work, "sdk"), PREFIX=prefix, OTHER=other)
            return subprocess.run(
                ["bash", SCRIPT, "--rehearse", built, os.path.join(work, "release")],
                env=environment,
                capture_output=True,
                text=True,
            )

    def test_reads_the_certificate_however_the_signer_is_named(self):
        for prefix in ("Signer #1", "V2 Signer:", "Signer (minSdkVersion=24, maxSdkVersion=36)"):
            with self.subTest(prefix):
                result = self.sign(prefix)
                self.assertEqual(result.returncode, 0, result.stderr)

    def test_refuses_another_certificate(self):
        result = self.sign("Signer #1", other="1234")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("should have", result.stderr)


if __name__ == "__main__":
    unittest.main()
