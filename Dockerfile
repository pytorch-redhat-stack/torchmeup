# syntax=docker/dockerfile:1
ARG BASE_IMAGE=fedora:42
ARG PYTHON_VERSION=3.11

FROM ${BASE_IMAGE} as dev-base
RUN dnf -y update && \
    dnf -y install --setopt=install_weak_deps=False --nodocs \
        @development-tools \
        ccache \
        cmake \
        curl \
        git \
        ca-certificates \
        libjpeg-turbo-devel \
        libpng-devel && \
    dnf clean all && rm -rf /var/cache/dnf
ENV PATH=/usr/lib64/ccache:$PATH
RUN mkdir -p /opt/ccache && ccache --set-config=cache_dir=/opt/ccache
ENV PATH=/opt/conda/bin:$PATH

FROM dev-base as conda
ARG PYTHON_VERSION=3.11
ARG TARGETPLATFORM
RUN case "${TARGETPLATFORM}" in \
        "linux/arm64")  MINICONDA_ARCH=aarch64 ;; \
        *)              MINICONDA_ARCH=x86_64 ;; \
    esac && \
    curl -fsSL -o /root/miniforge.sh \
      "https://github.com/conda-forge/miniforge/releases/latest/download/Miniforge3-Linux-${MINICONDA_ARCH}.sh"
RUN chmod +x /root/miniforge.sh && \
    bash /root/miniforge.sh -b -p /opt/conda && \
    rm /root/miniforge.sh && \
    /opt/conda/bin/conda install -y python=${PYTHON_VERSION} cmake conda-build pyyaml numpy ipython && \
    /opt/conda/bin/conda clean -ya

FROM dev-base as submodule-update
WORKDIR /opt/pytorch
COPY . .
RUN git submodule update --init --recursive || true

FROM conda as conda-installs
ARG PYTHON_VERSION=3.11
ARG CUDA_PATH=cu128
ARG TARGETPLATFORM
ARG CUDA_VERSION
RUN /opt/conda/bin/conda install -y -c conda-forge mamba && \
    /opt/conda/bin/mamba update -y -n base conda && \
    /opt/conda/bin/mamba install -y -c conda-forge python=${PYTHON_VERSION}
RUN case "${TARGETPLATFORM}" in \
        "linux/arm64") \
            /opt/conda/bin/pip install --upgrade --no-cache-dir \
              --index-url https://download.pytorch.org/whl/nightly/cpu \
              torch torchvision torchaudio ;; \
        *) \
            /opt/conda/bin/pip install --upgrade --no-cache-dir \
              --index-url https://download.pytorch.org/whl/nightly/${CUDA_PATH#.} \
              torch torchvision torchaudio ;; \
    esac && \
    /opt/conda/bin/pip install --upgrade --no-cache-dir torchelastic && \
    /opt/conda/bin/conda clean -ya
RUN python - <<'PY' || (test -n "${CUDA_VERSION}" && exit 1) || true
import torch
print("Torch version:", torch.__version__)
print("CUDA available:", torch.cuda.is_available(), "CUDA version:", torch.version.cuda)
PY

FROM ${BASE_IMAGE} as official
ARG PYTORCH_VERSION
ARG TRITON_VERSION
ARG TARGETPLATFORM
ARG CUDA_VERSION
RUN dnf -y update && \
    dnf -y install --setopt=install_weak_deps=False --nodocs \
        ca-certificates \
        libjpeg-turbo \
        libpng && \
    dnf clean all && rm -rf /var/cache/dnf
COPY --from=conda-installs /opt/conda /opt/conda
RUN if [ -n "${TRITON_VERSION}" ] && [ "${TARGETPLATFORM}" != "linux/arm64" ]; then \
        dnf -y install --setopt=install_weak_deps=False --nodocs gcc && \
        dnf clean all && rm -rf /var/cache/dnf ; \
    fi
ENV PATH=/opt/conda/bin:$PATH
ENV NVIDIA_VISIBLE_DEVICES=all
ENV NVIDIA_DRIVER_CAPABILITIES=compute,utility
ENV LD_LIBRARY_PATH=/usr/local/nvidia/lib:/usr/local/nvidia/lib64
ENV PATH=/usr/local/nvidia/bin:/usr/local/cuda/bin:$PATH
ENV PYTORCH_VERSION=${PYTORCH_VERSION}
WORKDIR /workspace

FROM official as dev
COPY --from=conda /opt/conda /opt/conda
COPY --from=submodule-update /opt/pytorch /opt/pytorch
WORKDIR /workspace

