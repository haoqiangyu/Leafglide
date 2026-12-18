"""Window benchmarks can take keyboard focus. Require explicit opt-in before open(1)."""
import os


def require_foreground():
    if os.environ.get("LEAF_ALLOW_FOREGROUND") != "1":
        raise SystemExit("Window measurements can take keyboard focus. "
                         "Run without --window or set LEAF_ALLOW_FOREGROUND=1 "
                         "only for an attended benchmark on a free desktop.")


def foreground_options():
    require_foreground()
    # Launch Services does not automatically forward this process's environment.
    return ["--env", "LEAF_ALLOW_FOREGROUND=1"]
