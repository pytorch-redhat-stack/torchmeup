# PyTorch on Fedora 42 (Podman-friendly) — README

## Overview
This Dockerfile builds a **Fedora 42** container image with a ready-to-use **PyTorch + torchvision + torchaudio** stack, optimized for **Podman** (rootless, cgroup v2). It uses **Miniforge (conda-forge)** + **mamba** for fast, reliable solves and installs **nightly wheels** (from `main`) by default—so you always get the latest builds without compiling from source.

### What you get
- **Fedora 42** base with a minimal runtime footprint (no weak deps, no docs).
- **Conda env** at `/opt/conda` with:
  - Python (`3.11` by default)
  - `torch`, `torchvision`, `torchaudio` from the **nightly wheels**  
    - `linux/amd64`: CUDA nightlies (`cu128` by default)  
    - `linux/arm64`: CPU nightlies
  - `torchelastic` preinstalled
- **ccache** wired in (`/usr/lib64/ccache` on PATH) to speed up any native builds you may do later.
- Optional **dev stage** with the PyTorch **source tree** at `/opt/pytorch` (submodules initialized).  
  The default `WORKDIR` is `/workspace` to avoid import shadowing.

---

## Why it builds faster & more safely (with Podman)
**Faster**
- **mamba** replaces slow conda SAT solves:
  ```dockerfile
  conda install -c conda-forge mamba
  mamba update -n base conda
  mamba install -c conda-forge python=${PYTHON_VERSION}
  ```
- Pulls **prebuilt wheels** (nightly) for torch/vision/audio instead of compiling.
- Uses `--no-cache-dir` and cleans conda caches to keep layers lean.

**Safer / Podman-friendly**
- **Rootless by default** with Podman → process isolation via user namespaces.
- Works cleanly on **cgroup v2** (default on modern Fedora).
- Stays on **conda-forge** endpoints (Miniforge default) → fewer SSL/CA surprises than `defaults`.
- Fedora packages installed with `--setopt=install_weak_deps=False --nodocs` to minimize attack surface.
- No `--privileged` or broad device mounts required. GPU use is opt-in via NVIDIA hooks (see below).

---

## Image stages & when to use them
- **`official` (runtime)**: slim runtime image with `/opt/conda` only.  
  Use this for running training/inference.
- **`dev` (tooling + sources)**: adds `/opt/pytorch` sources & build tools.  
  Default `WORKDIR=/workspace` (so `import torch` resolves to installed wheel, not the source tree).

---

## Build instructions (Podman)

### Single-arch (current machine)
```bash
podman build -t quay.io/<ns>/pytorch-fedora42:dev .
```

### Multi-arch (amd64 + arm64) and push to Quay
```bash
podman buildx build   --platform linux/amd64,linux/arm64   -t quay.io/<ns>/pytorch-fedora42:dev   --push .
```

> You may see warnings for unused build args (`CUDA_VERSION`, `PYTORCH_VERSION`, `TRITON_VERSION`). They’re optional.  
> To silence them, pass `--build-arg` or set empty defaults in the Dockerfile.

**Common build args**
- `PYTHON_VERSION=3.12` (default is `3.11`)
- `CUDA_PATH=cu128` (nightly CUDA index; e.g., `cu121` for older)
- `TARGETPLATFORM=linux/amd64|linux/arm64` (auto when using `buildx`)

---

## Run it (CPU & CUDA)

### CPU test
```bash
podman run -it --rm -w /workspace quay.io/<ns>/pytorch-fedora42:dev   python - <<'PY'
import torch, torchvision, torchaudio
print("torch:", torch.__version__)
print("vision:", torchvision.__version__)
print("audio:", torchaudio.__version__)
print("cuda_available:", torch.cuda.is_available(), "cuda_version:", torch.version.cuda)
PY
```

### NVIDIA GPU with Podman (rootless)
1) Install **nvidia-container-toolkit** on the host and enable OCI hooks (varies by distro).  
2) Run with the NVIDIA device annotation or hooks directory (one of these typically works):
```bash
# Using the nvidia device spec (CRI-O style)
podman run --rm   --device nvidia.com/gpu=all   quay.io/<ns>/pytorch-fedora42:dev   python -c "import torch; print(torch.cuda.is_available(), torch.version.cuda)"

# Or explicit hooks directory (Fedora/RHEL variants)
podman run --rm   --hooks-dir=/usr/share/containers/oci/hooks.d/   quay.io/<ns>/pytorch-fedora42:dev   python -c "import torch; print(torch.cuda.is_available(), torch.version.cuda)"
```
No `--privileged` needed. With **cgroup v2**, Podman handles resource accounting cleanly.

---

## Tags & registry
- Suggested tags:
  - `:dev` – nightly torch stack (default in this repo)
  - `:runtime` – `--target official` build, smaller runtime
  - `:py312`, `:cu121`, etc. – tastefully encode your variants

**Push**
```bash
podman login quay.io
podman push quay.io/<ns>/pytorch-fedora42:dev
```

---

## Switching between nightly (main) and stable
- **Nightly (default here):**
  ```dockerfile
  # amd64 (CUDA)
  pip install --index-url https://download.pytorch.org/whl/nightly/${CUDA_PATH#.}       torch torchvision torchaudio
  # arm64 (CPU)
  pip install --index-url https://download.pytorch.org/whl/nightly/cpu       torch torchvision torchaudio
  ```
- **Stable release (pin to CUDA 12.1 example):**
  ```dockerfile
  pip install --index-url https://download.pytorch.org/whl/cu121       torch torchvision torchaudio
  ```

---

## Troubleshooting

**1) `ModuleNotFoundError: No module named 'torch.version'`**  
You’re likely in the `dev` stage and `WORKDIR` pointed at the source tree (not here—defaults to `/workspace`). If you `cd /opt/pytorch`, Python will import from the source dir. Either:
- run with `-w /workspace`, or
- `python -c "import sys; sys.path.pop(0); import torch; ..."`

**2) SSL errors to `repo.anaconda.com`**  
This image uses **Miniforge (conda-forge)** and avoids `defaults` to prevent SSL/cert mismatch issues. If you must talk to `repo.anaconda.com`, set:
```
ENV SSL_CERT_FILE=/etc/pki/tls/certs/ca-bundle.crt
ENV REQUESTS_CA_BUNDLE=/etc/pki/tls/certs/ca-bundle.crt
```

**3) CUDA not detected**  
- Ensure host has a recent NVIDIA driver + `nvidia-container-toolkit`.  
- Try the hooks example above.  
- Confirm torch build:  
  `python -c "import torch; print(torch.__version__, torch.version.cuda)"`

**4) Quay path errors (`image not known`)**  
Use **one** namespace: `quay.io/<namespace>/<repo>:<tag>`, e.g.  
`quay.io/sumantro/pytorch-fedora42:dev`

---

## Security notes (rootless Podman)
- Avoid `--privileged`. Grant only what you need (e.g. `--device nvidia.com/gpu=all` for GPUs).
- Fedora SELinux + Podman defaults (seccomp, no weak deps) reduce attack surface.
- Keep images minimal; add dependencies in a separate dev image if necessary.

---

## Optional: Toolbx compatibility
For a Toolbox-friendly image:
```dockerfile
LABEL com.github.containers.toolbox="true"
```
(You may also add `shadow-utils`, `sudo` if you’ll use it interactively.)

---

## Maintenance tips
- To silence build ARG warnings, add defaults in the Dockerfile:
  ```dockerfile
  ARG PYTORCH_VERSION=""
  ARG TRITON_VERSION=""
  ARG CUDA_VERSION=""
  ```
- Pin exact torch/vision/audio versions if you want reproducible builds.

---

**Happy hacking!** If you want a companion **Makefile** (`make build`, `make push`, `make test-cpu`, `make test-cuda`) or a **runtime `:stable` variant**, I can add those next.
