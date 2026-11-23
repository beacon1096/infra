{
  lib,
  fetchurl,
  runCommand,
  unzip,
}:

let
  version = "18.2.0";
  schema = fetchurl {
    url = "https://github.com/amzxyz/rime-wanxiang/releases/download/v${version}/rime-wanxiang-base.zip";
    hash = "sha256-v9tluK2KiwxvP9/gzAPl81V+uUX/eujnZKnPDeRDZhw=";
  };
  model = fetchurl {
    # Upstream replaces the LTS asset; the hash deliberately rejects silent updates.
    url = "https://github.com/amzxyz/rime-wanxiang-data/releases/download/LTS/wanxiang-lts-zh-hans.gram";
    hash = "sha256-6d3VAbfVNrxeoTRvj5AK5JpxmgW+NJ4KF8sn5xcUPKU=";
  };
in
runCommand "rime-wanxiang-base-${version}"
  {
    nativeBuildInputs = [ unzip ];
    inherit version;
    passthru = { inherit model; };
    meta = {
      description = "Wanxiang Base full-pinyin schema with its pinned language model";
      homepage = "https://github.com/amzxyz/rime-wanxiang";
      license = lib.licenses.cc-by-40;
      platforms = lib.platforms.all;
    };
  }
  ''
    mkdir -p "$out/share/rime-data"
    unzip -q ${schema} -d "$out/share/rime-data"
    rm -rf "$out/share/rime-data/custom" "$out/share/rime-data/README.md"
    ln -s ${model} "$out/share/rime-data/wanxiang-lts-zh-hans.gram"
  ''
