package ai.flutterclaw.fc_native.sandbox

/**
 * Uses everything that the scripts of Hermes and OpenClaw rely on, once. Each line stands for a
 * command that fails on a plain BusyBox system or behaves differently there.
 */
internal object Conformance {
    const val PASSED = "sandbox: ok"

    val SCRIPT = """
        set -eu -o pipefail
        step() { current="${'$'}1"; }
        current=start
        trap 'echo "sandbox: failed at ${'$'}current"' ERR

        step bash
        FCPROBE_A=1 FCPROBE_B=2
        [ "${'$'}(echo ${'$'}{!FCPROBE_*})" = "FCPROBE_A FCPROBE_B" ]
        declare -F | grep -q step
        [ "${'$'}(compgen -A function step)" = step ]
        shopt -s expand_aliases
        alias fcprobe=true
        alias -p | grep -q fcprobe
        true | true
        [ "${'$'}{PIPESTATUS[*]}" = "0 0" ]
        [ "${'$'}(cat <(echo inner))" = inner ]

        step files
        work="${'$'}(mktemp -d)"
        cd "${'$'}work"
        printf 'one\ntwo\nthree\n' > a.txt
        [ "${'$'}(head -c 3 a.txt | base64)" = b25l ]
        [ "${'$'}(tail -n 1 a.txt)" = three ]
        [ "${'$'}(wc -l < a.txt)" -eq 3 ]
        [ "${'$'}(sha256sum a.txt | cut -c1-8)" = b6285c57 ]
        [ "${'$'}(awk 'NR == 2 { print toupper(${'$'}1) }' a.txt)" = TWO ]
        mv a.txt b.txt
        ln b.txt c.txt
        rm b.txt
        [ "${'$'}(sed -n 2p c.txt)" = two ]
        cp c.txt e.txt
        [ "${'$'}(stat -c %a "${'$'}work")" = 700 ]

        step search
        mkdir .hidden
        echo two > .hidden/d.txt
        [ "${'$'}(grep -rl --exclude-dir='.*' --include='e*' two "${'$'}work")" = "${'$'}work/e.txt" ]
        [ "${'$'}(find . -name 'e*' -printf '%f')" = e.txt ]
        [ "${'$'}(rg --files-with-matches -g 'e*' two)" = e.txt ]

        step programs
        [ "${'$'}(python3 -c 'print(6 * 7)')" = 42 ]
        [ "${'$'}(echo '{"a": [1, 2]}' | jq '.a[1]')" = 2 ]
        git init -q repository
        git -C repository -c user.name=a -c user.email=a@b commit -q --allow-empty -m first
        [ "${'$'}(git -C repository rev-list --count HEAD)" = 1 ]
        rm -r repository
        curl --version > /dev/null

        step processes
        sleep 5 &
        kill -0 ${'$'}!
        kill ${'$'}!
        wait ${'$'}! || [ ${'$'}? -eq 143 ]
        [ "${'$'}(id -u)" = 0 ]

        cd /
        rm -rf "${'$'}work"
        echo "$PASSED"
    """.trimIndent() + "\n"
}
