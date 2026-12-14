# app.py
import datetime
import os
import random
import socket
import subprocess
from flask import Flask

app = Flask(__name__)

# A simple list of completely neutral jokes.
JOKES = [
    "What has an eye, but cannot see? A needle.",
    "What kind of tree fits in your hand? A palm tree.",
    "What gets wet while drying? A towel.",
    "Why can't a bicycle stand on its own? It's two tired.",
]

@app.route("/")
def tell_a_joke():
    joke = random.choice(JOKES)
    hostname = socket.gethostname()
    return f"{joke}\n(Served by: {hostname})\n"


@app.route("/health")
def tell_health():
    return f"Ok"



@app.route("/storage")
def tell_storage():
    """Report the /global-data volume: its df, and a write-then-read proof.

    The proof matters more than df: df can describe the container filesystem if the
    volume is not mounted, while a file that survives in the volume cannot.
    """
    data_dir = os.environ.get("GLOBAL_DATA_DIR", "/global-data")
    hostname = socket.gethostname()
    lines = [f"data dir: {data_dir}", f"(Served by: {hostname})"]

    try:
        df = subprocess.run(["df", "-h", data_dir], capture_output=True,
                            text=True, timeout=5, check=False)
        output = (df.stdout or df.stderr).strip()
        lines.append(output if output else "df: no output")
    except (OSError, subprocess.SubprocessError) as exc:
        lines.append(f"df failed: {exc}")

    marker = os.path.join(data_dir, "access-check")
    stamp = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    payload = f"{hostname} {stamp}"
    try:
        with open(marker, "w", encoding="utf-8") as handle:
            handle.write(payload + "\n")
        with open(marker, encoding="utf-8") as handle:
            read_back = handle.read().strip()
        lines.append(f"write+read: ok ({read_back})")
    except OSError as exc:
        lines.append(f"write+read: failed ({exc})")

    return "\n".join(lines) + "\n"


@app.route("/health/hostname")
def tell_hostname():
    hostname = socket.gethostname()
    return f"(Served by: {hostname})\n"



if __name__ == "__main__":
    app.run(host='0.0.0.0', port=8080)
