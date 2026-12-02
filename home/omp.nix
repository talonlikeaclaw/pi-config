{ dotfiles, lib, pkgs, ... }@args:

let
  version = "18.20.0";

  # Each skill repository is a separate flake input, linked at the path that
  # omp's config.yml expects under ~/.omp/agent/skill-sources/<name>. The link
  # points at the repository root so the customDirectories entries in
  # dotfiles/omp/.omp/agent/config.yml (which append /skills, /skills/engineering
  # or /.agents/skills) resolve.
  skillSources = {
    caveman = args.skill-caveman;
    ponytail = args.skill-ponytail;
    anthropics-skills = args.skill-anthropics;
    vercel-agent-skills = args.skill-vercel;
    mattpocock-skills = args.skill-mattpocock;
    supabase-agent-skills = args.skill-supabase;
    impeccable = args.skill-impeccable;
  };

  # The dotfiles config as compact JSON, so the activation script can resolve
  # any schema key ("theme.dark", "modelRoles", …) without a YAML parser.
  declaredConfig = pkgs.runCommand "omp-dotfiles-config.json" { nativeBuildInputs = [ pkgs.yq-go ]; } ''
    yq -o=json '.' ${dotfiles}/omp/.omp/agent/config.yml > $out
  '';

  omp = pkgs.stdenvNoCC.mkDerivation {
    pname = "omp";
    inherit version;

    src = pkgs.fetchurl {
      url = "https://github.com/can1357/oh-my-pi/releases/download/v${version}/omp-linux-arm64";
      hash = "sha256-i14ZfbfFi366v4PG8DWX+JuuOnZqhMZIGzqUKhJfXiI=";
    };

    dontUnpack = true;

    installPhase = ''
      install -Dm755 "$src" "$out/bin/omp"
    '';
  };
in
{
  home.packages = [ omp ];

  home.file = lib.optionalAttrs (builtins.pathExists "${dotfiles}/omp/.omp/agent/mcp.json") {
    ".omp/agent/mcp.json".source = "${dotfiles}/omp/.omp/agent/mcp.json";
  }
  // lib.optionalAttrs (builtins.pathExists "${dotfiles}/omp/.omp/agent/models.yml") {
    # Provider/model map. omp reads it at startup and writes its catalog to
    # models.db, so a read-only store link is safe; config.yml's modelRoles
    # reference providers defined here.
    ".omp/agent/models.yml".source = "${dotfiles}/omp/.omp/agent/models.yml";
  }
  // {
    # config.yml declares these as skills.customDirectories; without the links
    # omp silently loads zero skills on this host.
    ".omp/agent/skill-sources".source = pkgs.linkFarm "omp-skill-sources" (
      lib.mapAttrsToList (name: path: {
        inherit name;
        inherit path;
      }) skillSources
    );
    ".omp/agent/manual-skills".source = "${dotfiles}/omp/.omp/agent/manual-skills";
    # manual-skills/superpowers reads its workflows from this path.
    ".omp/agent/skills/superpowers/reference".source = args.skill-superpowers;
  };

  # OMP writes preferences atomically; a Home Manager source link points into
  # /nix/store and therefore cannot serve as its live configuration file. The
  # copy below seeds a fresh install; on every switch each key the dotfiles
  # config declares is re-applied to the live file, so dotfiles stays
  # authoritative even though omp rewrites its own file at runtime.
  # setupVersion is omp's migration marker and is never copied back.
  home.activation.installOmpConfig = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    config="$HOME/.omp/agent/config.yml"

    if [ -L "$config" ]; then
      rm "$config"
    fi

    if [ ! -e "$config" ]; then
      mkdir -p "$(dirname "$config")"
      cp "${dotfiles}/omp/.omp/agent/config.yml" "$config"
      chmod u+w "$config"
    fi

    for key in $(${omp}/bin/omp config list --json | ${pkgs.jq}/bin/jq -r 'keys[]'); do
      case "$key" in
        setupVersion) continue ;;
      esac
      value=$(${pkgs.jq}/bin/jq -c --arg k "$key" '(try getpath($k | split(".")) catch null) | select(. != null)' "${declaredConfig}")
      if [ -n "$value" ]; then
        ${omp}/bin/omp config set "$key" -- "$value" >/dev/null
      fi
    done
  '';
}
