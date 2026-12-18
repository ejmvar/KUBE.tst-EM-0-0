Current:
minimal app, 
curl 
## Running the tests

The suite runs inside the project environment, not outside it. `uv` owns the virtualenv and the
lock file, so the runner is the supported path:

```bash
make backend-test-local      # cd backend && uv run --group dev pytest tests/test_app_local.py -q
```

If `uv` is missing, install it where you work on the project (it ships as a single binary):

```bash
curl -LsSf https://astral.sh/uv/install.sh | sh     # or: pipx install uv
cd backend && uv sync --group dev
```

**Why not install `uv` inside an agent sandbox to "make the tests run":** the sandbox is not the
project environment. A virtualenv built there is not the one contributors use, does not match the
lock file the project pins, and its result says nothing about a fresh clone. The honest options are
running the suite where the project lives, or reporting it as not run — installing tooling in a
disposable sandbox turns a missing check into a misleading pass.
