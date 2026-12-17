{
  lib,
  gcc14Stdenv,
  cmake,
  ninja,
  makeWrapper,
  autoAddDriverRunpath,
  patchelf,
  fetchFromGitHub,
  python3,
  cudaPackages_13_0,
  cudaArchitectures ? "75-real;86-real",
}:

let
  cudaPackages = cudaPackages_13_0;
  stdenv = gcc14Stdenv;
  inherit (cudaPackages)
    cuda_nvcc
    cuda_cudart
    cuda_crt
    libnvvm
    libcublas
    cuda_nvml_dev
    ;

  # FindCUDAToolkit resolves the toolkit root from nvcc's path. Keep headers
  # limited to cudart and crt so compiler-id probing does not pull cccl/libcu++.
  cudaRoot = stdenv.mkDerivation {
    name = "strata-cuda-root";
    dontBuild = true;
    dontConfigure = true;
    dontUnpack = true;
    dontFixup = true;
    preferLocalBuild = true;
    installPhase = ''
      runHook preInstall
      mkdir -p $out/bin $out/include $out/lib $out/nvvm
      cp -rs ${cuda_cudart}/include/. $out/include/
      cp -rs ${cuda_crt}/include/. $out/include/ 2>/dev/null || true
      ln -s ${cuda_nvcc}/bin/* $out/bin/
      if [ -e ${libnvvm}/libdevice ]; then
        ln -s ${libnvvm}/libdevice $out/nvvm/libdevice
      else
        ln -s ${libnvvm}/nvvm/libdevice $out/nvvm/libdevice
      fi
      ln -s ${cuda_cudart}/lib/* $out/lib/ 2>/dev/null || true
      if [ -d ${cuda_nvcc}/lib ]; then
        ln -sf ${cuda_nvcc}/lib/* $out/lib/ 2>/dev/null || true
      fi
      if [ -d ${libcublas.lib}/lib ]; then
        ln -sf ${libcublas.lib}/lib/* $out/lib/ 2>/dev/null || true
      fi
      runHook postInstall
    '';
    meta = {
      license = lib.licenses.unfree;
      platforms = lib.platforms.linux;
    };
  };

  serverPython = python3.withPackages (ps: [
    ps.numpy
    ps.jinja2
    ps.regex
    ps.pyyaml
    ps.tqdm
    ps.requests
    ps.pillow
    ps.psutil
    ps.zstandard
  ]);

  runtimeLibPath = lib.makeLibraryPath [
    cuda_cudart
    libcublas.lib
    stdenv.cc.cc.lib
  ];
in
stdenv.mkDerivation {
  pname = "strata-engine";
  version = "0.2.33";

  src = fetchFromGitHub {
    owner = "Niko1221";
    repo = "Strata";
    rev = "4f07a6b1821ddb9f367ed113d68341d7761b1ceb"; # v0.2.33 (engine 0.1.83)
    hash = "sha256-FDaoW9R0OmXOpItJUHw4pEuYBhMrSedDLF4ggmIyowU=";
  };

  nativeBuildInputs = [
    cmake
    ninja
    cudaRoot
    makeWrapper
    autoAddDriverRunpath
    patchelf
  ];

  buildInputs = [
    cuda_cudart
    cuda_crt
    cuda_nvml_dev
  ];

  NVCC_PREPEND_FLAGS = lib.concatStringsSep " " [
    "-ccbin"
    "${stdenv.cc}/bin/g++"
    "-isystem"
    "${cuda_cudart}/include"
    "-isystem"
    "${cuda_crt}/include"
    "-isystem"
    "${libcublas.include}/include"
    "-isystem"
    "${cuda_nvml_dev}/include"
  ];

  strictDeps = true;

  sourceRoot = "source/engine";

  cmakeFlags = [
    "-DCMAKE_BUILD_TYPE=Release"
    "-DSTRATA_ENABLE_CUDA=ON"
    "-DSTRATA_BUILD_TESTS=OFF"
    "-DSTRATA_BUILD_INKLING=OFF"
    "-DSTRATA_BUILD_INKLING2=OFF"
    "-DSTRATA_EXPERIMENTAL_SM60=OFF"
    "-DSTRATA_GEOMETRY=q4_lite"
    "-DCMAKE_CUDA_ARCHITECTURES=${cudaArchitectures}"
    "-DCMAKE_CUDA_COMPILER=${cudaRoot}/bin/nvcc"
    "-DCMAKE_CUDA_HOST_COMPILER=${stdenv.cc}/bin/g++"
    "-DCUDAToolkit_ROOT=${cudaRoot}"
    "-DCUDAToolkit_LIBRARY_DIR=${cudaRoot}/lib"
    "-DCUDA_cuda_driver_LIBRARY=${cuda_cudart}/lib/stubs/libcuda.so"
  ];

  ninjaFlags = [ "strata" ];

  installPhase = ''
    runHook preInstall
    bin_path=$(find . -type f -name strata -perm -u+x 2>/dev/null | head -n 1)
    if [ -z "$bin_path" ]; then
      echo "strata binary not found in build directory" >&2
      find . -maxdepth 3 -type f -name "strata*" -perm -u+x >&2
      exit 1
    fi
    install -Dm755 "$bin_path" "$out/bin/strata"

    mkdir -p "$out/share/strata"
    cp -r "$NIX_BUILD_TOP/source/terminal" "$out/share/strata/terminal"
    runHook postInstall
  '';

  postFixup = ''
    mkdir -p "$out/libexec"
    for b in "$out/bin"/*; do
      [ -f "$b" ] || continue
      n=$(basename "$b")
      mv "$b" "$out/libexec/$n"
      rpath=$(patchelf --print-rpath "$out/libexec/$n" || true)
      cleaned=$(printf '%s' "$rpath" | tr ':' '\n' | grep -v '/stubs$' | paste -sd ':' -)
      patchelf --set-rpath "/run/opengl-driver/lib''${cleaned:+:$cleaned}" "$out/libexec/$n"
      makeWrapper "$out/libexec/$n" "$b" \
        --prefix LD_LIBRARY_PATH : "/run/opengl-driver/lib:${runtimeLibPath}"
    done

    makeWrapper "${serverPython}/bin/python3" "$out/bin/strata-server" \
      --add-flags "$out/share/strata/terminal/serve/server.py" \
      --set PYTHONDONTWRITEBYTECODE 1 \
      --prefix PYTHONPATH : "$out/share/strata/terminal" \
      --prefix LD_LIBRARY_PATH : "/run/opengl-driver/lib:${runtimeLibPath}"
  '';

  meta = with lib; {
    description = "Strata inference engine and OpenAI/Anthropic server (q4_lite, CUDA ${cudaArchitectures})";
    homepage = "https://github.com/Niko1221/Strata";
    license = licenses.unfree;
    platforms = [ "x86_64-linux" ];
  };
}
