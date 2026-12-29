import Foundation

/// Opens the new copy of F13 after an update has replaced the old one.
public enum Reopen {
    /// Only this person's copy: someone else logged in to the same Mac may have F13 open too. A program that Claude
    /// started with `--mcp` has the same name and is not the app.
    public static let isRunning = isRunning(named: "F13")

    static func isRunning(named name: String) -> String {
        "/usr/bin/pgrep -U \"$(/usr/bin/id -u)\" -x \(name) | { while read -r p; do "
            + "/bin/ps -o args= -p \"$p\" | /usr/bin/grep -qv -e ' --mcp$' && exit 0; done; exit 1; }"
    }

    /// Run by `/bin/sh` with the app, the process that is ending and an argument for the new copy.
    ///
    /// For about a second macOS may still take the ended copy for a running one. `open` then starts nothing and reports
    /// no error, so the script looks whether F13 really runs and tries again.
    public static func script(open: String = "/usr/bin/open", isRunning: String = isRunning) -> String {
        """
        while /bin/kill -0 "$1" 2>/dev/null; do sleep 0.2; done
        for try in 1 2 3 4 5 6 7 8 9 10; do
          \(open) -g "$0" --args "$2"
          for tenth in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30; do
            \(isRunning) >/dev/null && exit 0
            sleep 0.1
          done
        done
        exit 1
        """
    }
}
