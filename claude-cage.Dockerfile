# Same Ubuntu release as the host (serenity), so apt versions match it
FROM ubuntu:26.04

ENV DEBIAN_FRONTEND=noninteractive \
    NVIDIA_DRIVER_CAPABILITIES=compute,utility

# The NVIDIA driver (libcuda, libnvidia-ml) is injected from the host at run
# time (--runtime=nvidia). Ubuntu's CUDA toolkit depends on a driver package;
# this empty stub satisfies that, so no second, mismatched driver is installed.
RUN mkdir -p /tmp/stub/DEBIAN \
    && printf '%s\n' \
        'Package: cage-host-nvidia-driver' \
        'Version: 1.0' \
        'Architecture: all' \
        'Maintainer: claude-cage' \
        'Provides: libcuda.so.1 (= 999), libnvidia-ml.so.1 (= 999)' \
        'Description: placeholder: the host NVIDIA driver is injected at run time' \
        > /tmp/stub/DEBIAN/control \
    && dpkg-deb --build /tmp/stub /tmp/stub.deb \
    && dpkg -i /tmp/stub.deb \
    && rm -rf /tmp/stub /tmp/stub.deb

RUN apt-get update && apt-get install -y --no-install-recommends \
    # C++ toolchain (g++-13: nvcc 12.4's host compiler). clang and clangd use the
    # newest GCC present (16, brought in by gfortran-16), so they need its
    # libstdc++ headers; without libstdc++-16-dev they cannot find <iostream>
    build-essential cmake ninja-build clang clangd gdb g++-13 libstdc++-16-dev \
    pkgconf ccache lld libomp-dev clang-format clang-tidy cppcheck valgrind \
    libboost-all-dev libeigen3-dev libgtest-dev libgmock-dev libbenchmark-dev libfmt-dev \
    libspdlog-dev nlohmann-json3-dev libtclap-dev \
    # Numerics: NLopt (C and C++ APIs), GSL, Armadillo/LAPACKE/OpenBLAS, Ceres
    libnlopt-dev libnlopt-cxx-dev libgsl-dev libarmadillo-dev liblapacke-dev \
    libopenblas-dev libceres-dev \
    # CUDA 12.4, the same toolkit as the host
    nvidia-cuda-toolkit \
    # Scientific / imaging (bc: used by ANTs and FSL scripts). ITK 5.4 depends on
    # VTK 9.5, GDCM, DCMTK and MINC; they are listed for code that links them directly.
    # Teem: NRRD tools (Debian names them teem-unu, teem-tend, ...) and its C library
    libhdf5-dev libfftw3-dev libnifti-dev libopencv-dev dcm2niix mrtrix3 trash-cli bc \
    libinsighttoolkit5-dev libvtk9-dev libgdcm-dev libdcmtk-dev libminc-dev \
    dcmtk libgdcm-tools vtk-dicom-tools teem-apps libteem-dev \
    # Documents: pandoc and the host's TeX set, for markdown -> PDF
    pandoc lmodern texlive texlive-latex-extra texlive-luatex texlive-pictures \
    texlive-science texlive-bibtex-extra texlive-plain-generic texlive-extra-utils \
    texlive-font-utils texlive-lang-greek ghostscript tex-gyre fonts-texgyre \
    fonts-texgyre-math tipa biber latexmk ps2eps \
    # Reading PDFs: Claude Code's Read tool renders PDF pages with pdftoppm;
    # pdftotext, pdfinfo and pdfimages have no equivalent in ghostscript or texlive
    poppler-utils \
    # Python, with an imaging stack in the system site-packages (a venv sees
    # these only when made with --system-site-packages; conda envs never do)
    python3 python3-pip python3-venv \
    python3-numpy python3-scipy python3-nibabel python3-pydicom python3-gdcm python3-h5py \
    python3-pandas python3-matplotlib python3-seaborn python3-skimage python3-sklearn \
    python3-dipy \
    # CLI tools
    git ripgrep fd-find fzf curl wget jq neovim ca-certificates rsync zip unzip \
    && rm -rf /var/lib/apt/lists/* \
    && found="$(find /usr/lib /lib -name 'libcuda.so.*.*' -o -name 'libnvidia-ml.so.*.*')" \
    && { [ -z "$found" ] || { echo "driver libraries in the image: $found" >&2; exit 1; }; }

# fd-find installs as fdfind on Ubuntu; alias it
RUN ln -sf /usr/bin/fdfind /usr/local/bin/fd
