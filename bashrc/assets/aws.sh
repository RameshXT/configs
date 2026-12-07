_aws_pick_session() {
  local -a sessions labels
  local prev_line=""
  while IFS= read -r line; do
    if [[ "$line" =~ ^\[sso-session[[:space:]]+([^]]+)\]$ ]]; then
      local name="${BASH_REMATCH[1]%$'\r'}"
      local label
      if [[ "$prev_line" =~ ^#[[:space:]]*display_name[[:space:]]*=[[:space:]]*(.+)$ ]]; then
        label="${BASH_REMATCH[1]%$'\r'}"
      else
        case "$name" in
          smaitic) label="Smaitic Labs" ;;
          smaitik) label="Smaitic Venture Stage" ;;
          smaitik-prod) label="Smaitic Venture Prod" ;;
          smaitik-obs) label="Smaitic Venture Observability" ;;
          *) label="$name" ;;
        esac
      fi
      sessions+=("$name")
      labels+=("$label")
    fi
    prev_line="$line"
  done < "$HOME/.aws/config"

  if [ ${#sessions[@]} -eq 0 ]; then
    echo "No sso-session blocks found in ~/.aws/config" >&2
    return 1
  fi

  labels+=("[Abort]")
  sessions+=("__ABORT__")

  local idx=0 total=${#labels[@]}
  local ESC=$'\033'

  tput civis >/dev/tty 2>/dev/null
  trap 'tput cnorm >/dev/tty 2>/dev/null' RETURN INT TERM

  local i
  for i in "${!labels[@]}"; do
    if [ "$i" -eq "$idx" ]; then
      printf "\e[32m> %s\e[0m\n" "${labels[$i]}" >&2
    else
      printf "  %s\n" "${labels[$i]}" >&2
    fi
  done

  while true; do
    IFS= read -rsn1 key
    if [[ "$key" == "$ESC" ]]; then
      IFS= read -rsn2 -t 0.1 seq
      key="$ESC$seq"
    fi
    case "$key" in
      "${ESC}[A"|"k")
        (( idx = (idx - 1 + total) % total ))
        ;;
      "${ESC}[B"|"j")
        (( idx = (idx + 1) % total ))
        ;;
      "")
        break
        ;;
      "q"|$'\x03')
        tput cnorm >/dev/tty 2>/dev/null
        printf "\n" >&2
        return 1
        ;;
    esac
    printf "\e[%dA" "$total" >&2
    for i in "${!labels[@]}"; do
      if [ "$i" -eq "$idx" ]; then
        printf "\e[32m> %s\e[0m\n" "${labels[$i]}" >&2
      else
        printf "  %s\n" "${labels[$i]}" >&2
      fi
    done
  done

  tput cnorm >/dev/tty 2>/dev/null
  printf "\n" >&2
  if [ "${sessions[$idx]}" = "__ABORT__" ]; then
    echo "Login aborted." >&2
    return 1
  fi
  echo "${sessions[$idx]}"
}

_aws_pick_switch_type() {
  local -a labels=("profile" "access" "[Abort]")
  local -a values=("profile" "access" "__ABORT__")
  local idx=0 total=${#labels[@]} ESC=$'\033' i
  tput civis >/dev/tty 2>/dev/null
  trap 'tput cnorm >/dev/tty 2>/dev/null' RETURN INT TERM

  for i in "${!labels[@]}"; do
    [ "$i" -eq "$idx" ] && printf "\e[32m> %s\e[0m\n" "${labels[$i]}" >&2 || printf "  %s\n" "${labels[$i]}" >&2
  done

  while true; do
    IFS= read -rsn1 key
    [[ "$key" == "$ESC" ]] && { IFS= read -rsn2 -t 0.1 seq; key="$ESC$seq"; }
    case "$key" in
      "${ESC}[A"|"k") (( idx = (idx - 1 + total) % total )) ;;
      "${ESC}[B"|"j") (( idx = (idx + 1) % total )) ;;
      "") break ;;
      "q"|$'\x03') tput cnorm >/dev/tty 2>/dev/null; printf "\n" >&2; return 1 ;;
    esac
    printf "\e[%dA" "$total" >&2
    for i in "${!labels[@]}"; do
      [ "$i" -eq "$idx" ] && printf "\e[32m> %s\e[0m\n" "${labels[$i]}" >&2 || printf "  %s\n" "${labels[$i]}" >&2
    done
  done

  tput cnorm >/dev/tty 2>/dev/null
  printf "\n" >&2
  [ "${values[$idx]}" = "__ABORT__" ] && return 1
  echo "${values[$idx]}"
}

_aws_resolve_session() {
  local s_lower=$(echo "$*" | tr '[:upper:]' '[:lower:]')
  case "$s_lower" in
    *obs*|*observability*|*smaitik-obs*|*svpl-obs*)
      echo "smaitik-obs"
      ;;
    *prod*|*production*|*smaitik-prod*|*svpl-prod*)
      echo "smaitik-prod"
      ;;
    *eng*|*stage*|*smaitik*|*svpl-eng*|*svpl-stage*)
      echo "smaitik"
      ;;
    *lab*|*smaitic*)
      echo "smaitic"
      ;;
    *)
      if grep -q "^\[sso-session[[:space:]]\+$1\]" "$HOME/.aws/config" 2>/dev/null; then
        echo "$1"
      else
        echo ""
      fi
      ;;
  esac
}

_aws_get_display_name() {
  local session="$1" prev_line="" line
  while IFS= read -r line; do
    local clean="${line%$'\r'}"
    if [[ "$clean" =~ ^\[sso-session[[:space:]]+([^]]+)\]$ ]]; then
      local sname="${BASH_REMATCH[1]%$'\r'}"
      if [ "$sname" = "$session" ]; then
        if [[ "$prev_line" =~ ^#[[:space:]]*display_name[[:space:]]*=[[:space:]]*(.+)$ ]]; then
          echo "${BASH_REMATCH[1]%$'\r'}"
          return 0
        fi
        break
      fi
    fi
    prev_line="$clean"
  done < "$HOME/.aws/config"

  case "$session" in
    smaitic) echo "Smaitic Labs" ;;
    smaitik) echo "Smaitic Venture Stage" ;;
    smaitik-prod) echo "Smaitic Venture Prod" ;;
    smaitik-obs) echo "Smaitic Venture Observability" ;;
    *) echo "$session" ;;
  esac
}

_aws_ensure_account_id() {
  local session="$1"
  local acct_id="" cur_profile="" cur_session="" line needs_update=0
  local config_file="$HOME/.aws/config"

  [ ! -f "$config_file" ] && return 0

  while IFS= read -r line; do
    local clean="${line%$'\r'}"
    if [[ "$clean" =~ ^\[profile[[:space:]]+([^]]+)\]$ ]]; then
      cur_profile="${BASH_REMATCH[1]%$'\r'}"
      cur_session=""
    elif [[ "$clean" =~ ^sso_session[[:space:]]*=[[:space:]]*(.+)$ ]]; then
      cur_session="${BASH_REMATCH[1]%$'\r'}"
      cur_session="${cur_session#"${cur_session%%[![:space:]]*}"}"
      cur_session="${cur_session%"${cur_session##*[![:space:]]}"}"
    elif [[ "$clean" =~ ^sso_account_id[[:space:]]*=[[:space:]]*(.+)$ ]]; then
      local val="${BASH_REMATCH[1]%$'\r'}"
      val="${val#"${val%%[![:space:]]*}"}"
      val="${val%"${val##*[![:space:]]}"}"
      if [ "$cur_session" = "$session" ]; then
        if [[ ! "$val" =~ ^[0-9]{12}$ ]]; then
          needs_update=1
          break
        fi
      fi
    elif [[ "$clean" =~ ^\[.*\]$ ]]; then
      cur_profile=""
      cur_session=""
    fi
  done < "$config_file"

  if [ $needs_update -eq 1 ]; then
    local disp_name
    disp_name=$(_aws_get_display_name "$session")
    echo -e -n "\n\e[33m[AWS]\e[0m Account ID not configured for \e[32m$disp_name\e[0m.\nEnter 12-digit AWS Account ID: " >&2
    read -r acct_id </dev/tty
    acct_id=$(echo "$acct_id" | tr -d ' \r\n')

    if [[ ! "$acct_id" =~ ^[0-9]{12}$ ]]; then
      echo "Invalid Account ID (must be exactly 12 numeric digits). Aborting login." >&2
      return 1
    fi

    local tmp_file="${config_file}.tmp"
    awk -v target_sess="$session" -v new_acct="$acct_id" '
      function flush_block() {
        if (block != "") {
          if (is_profile && block_sess == target_sess) {
            if (has_acct) {
              sub(/sso_account_id[ \t]*=[ \t]*[^\r\n]+/, "sso_account_id = " new_acct, block)
            } else {
              block = block "\nsso_account_id = " new_acct
            }
          }
          printf "%s", block
          block = ""
        }
      }
      /^\[/ {
        flush_block()
        is_profile = ($0 ~ /^\[profile /)
        block_sess = ""
        has_acct = 0
        block = $0 "\n"
        next
      }
      {
        if ($0 ~ /^[ \t]*sso_session[ \t]*=/) {
          split($0, a, "=")
          gsub(/^[ \t]+|[ \t\r]+$/, "", a[2])
          block_sess = a[2]
        }
        if ($0 ~ /^[ \t]*sso_account_id[ \t]*=/) {
          has_acct = 1
        }
        block = block $0 "\n"
      }
      END { flush_block() }
    ' "$config_file" > "$tmp_file" && mv "$tmp_file" "$config_file"

    echo -e "\e[32m[OK]\e[0m Saved Account ID $acct_id for $disp_name in ~/.aws/config\n" >&2
  fi
  return 0
}

_aws_get_profile_info() {
  local target_prof="$1"
  local cur_profile="" cur_session="" cur_role="" cur_region="" line
  while IFS= read -r line; do
    local clean="${line%$'\r'}"
    if [[ "$clean" =~ ^\[profile[[:space:]]+([^]]+)\]$ ]]; then
      if [ "$cur_profile" = "$target_prof" ]; then
        echo "$cur_session|$cur_role|$cur_region"
        return 0
      fi
      cur_profile="${BASH_REMATCH[1]%$'\r'}"
      cur_session=""
      cur_role=""
      cur_region=""
    elif [[ "$clean" =~ ^sso_session[[:space:]]*=[[:space:]]*(.+)$ ]]; then
      cur_session="${BASH_REMATCH[1]%$'\r'}"
      cur_session="${cur_session#"${cur_session%%[![:space:]]*}"}"
      cur_session="${cur_session%"${cur_session##*[![:space:]]}"}"
    elif [[ "$clean" =~ ^sso_role_name[[:space:]]*=[[:space:]]*(.+)$ ]]; then
      cur_role="${BASH_REMATCH[1]%$'\r'}"
      cur_role="${cur_role#"${cur_role%%[![:space:]]*}"}"
      cur_role="${cur_role%"${cur_role##*[![:space:]]}"}"
    elif [[ "$clean" =~ ^region[[:space:]]*=[[:space:]]*(.+)$ ]]; then
      cur_region="${BASH_REMATCH[1]%$'\r'}"
      cur_region="${cur_region#"${cur_region%%[![:space:]]*}"}"
      cur_region="${cur_region%"${cur_region##*[![:space:]]}"}"
    elif [[ "$clean" =~ ^\[.*\]$ ]]; then
      if [ "$cur_profile" = "$target_prof" ]; then
        echo "$cur_session|$cur_role|$cur_region"
        return 0
      fi
      cur_profile=""
      cur_session=""
      cur_role=""
      cur_region=""
    fi
  done < "$HOME/.aws/config"
  if [ "$cur_profile" = "$target_prof" ]; then
    echo "$cur_session|$cur_role|$cur_region"
    return 0
  fi
}

_aws_resolve_profile() {
  local target="$1" target_sess="$2"
  local cur_profile="" cur_session="" cur_role="" cur_region="" line
  local -a avail_roles
  local cross_session="" cross_role="" cross_prof="" cross_reg=""
  local matched_prof="" matched_role="" matched_reg="" matched_sess=""

  _check_prof() {
    if [ -n "$cur_profile" ]; then
      local is_match=0
      local t_lower=$(echo "$target" | tr '[:upper:]' '[:lower:]')
      local r_lower=$(echo "$cur_role" | tr '[:upper:]' '[:lower:]')
      local p_lower=$(echo "$cur_profile" | tr '[:upper:]' '[:lower:]')

      if [ "$t_lower" = "$p_lower" ] || [ "$t_lower" = "$r_lower" ] || \
         [ "$t_lower" = "power" -a "${r_lower}" = "poweruseraccess" ] || \
         [ "$t_lower" = "read" -a "${r_lower}" = "readonlyaccess" ] || \
         [ "$t_lower" = "lead" -a "${r_lower}" = "leaduseraccess" ] || \
         [ "$t_lower" = "ops" -a "${r_lower}" = "productionoperations" ] || \
         [ "$t_lower" = "prodops" -a "${r_lower}" = "productionoperations" ] || \
         [ "$t_lower" = "admin" -a "${r_lower}" = "administratoraccess" ]; then
        is_match=1
      fi

      if [ -z "$target_sess" ] || [ "$cur_session" = "$target_sess" ]; then
        avail_roles+=("${cur_role:-$cur_profile}")
        if [ $is_match -eq 1 ] && [ -z "$matched_prof" ]; then
          matched_prof="$cur_profile"
          matched_role="${cur_role:-$cur_profile}"
          matched_reg="${cur_region:-ap-south-1}"
          matched_sess="$cur_session"
        fi
      elif [ $is_match -eq 1 ]; then
        cross_session="$cur_session"
        cross_role="${cur_role:-$cur_profile}"
        cross_prof="$cur_profile"
        cross_reg="${cur_region:-ap-south-1}"
      fi
    fi
  }

  while IFS= read -r line; do
    local clean="${line%$'\r'}"
    if [[ "$clean" =~ ^\[profile[[:space:]]+([^]]+)\]$ ]]; then
      _check_prof
      cur_profile="${BASH_REMATCH[1]%$'\r'}"
      cur_session=""
      cur_role=""
      cur_region=""
    elif [[ "$clean" =~ ^sso_session[[:space:]]*=[[:space:]]*(.+)$ ]]; then
      cur_session="${BASH_REMATCH[1]%$'\r'}"
      cur_session="${cur_session#"${cur_session%%[![:space:]]*}"}"
      cur_session="${cur_session%"${cur_session##*[![:space:]]}"}"
    elif [[ "$clean" =~ ^sso_role_name[[:space:]]*=[[:space:]]*(.+)$ ]]; then
      cur_role="${BASH_REMATCH[1]%$'\r'}"
      cur_role="${cur_role#"${cur_role%%[![:space:]]*}"}"
      cur_role="${cur_role%"${cur_role##*[![:space:]]}"}"
    elif [[ "$clean" =~ ^region[[:space:]]*=[[:space:]]*(.+)$ ]]; then
      cur_region="${BASH_REMATCH[1]%$'\r'}"
      cur_region="${cur_region#"${cur_region%%[![:space:]]*}"}"
      cur_region="${cur_region%"${cur_region##*[![:space:]]}"}"
    elif [[ "$clean" =~ ^\[.*\]$ ]]; then
      _check_prof
      cur_profile=""
      cur_session=""
      cur_role=""
      cur_region=""
    fi
  done < "$HOME/.aws/config"
  _check_prof
  unset -f _check_prof

  if [ -z "$matched_prof" ] && [ -n "$target_sess" ]; then
    local -a dyn_roles=()
    while IFS= read -r r; do
      [ -n "$r" ] && dyn_roles+=("$r")
    done < <(_aws_fetch_dynamic_roles "$target_sess" 2>/dev/null)

    local t_lower r_match=""
    t_lower=$(echo "$target" | tr '[:upper:]' '[:lower:]')
    for r in "${dyn_roles[@]}"; do
      avail_roles+=("$r")
      local r_lower=$(echo "$r" | tr '[:upper:]' '[:lower:]')
      if [ "$t_lower" = "$r_lower" ] || \
         [ "$t_lower" = "power" -a "$r_lower" = "poweruseraccess" ] || \
         [ "$t_lower" = "read" -a "$r_lower" = "readonlyaccess" ] || \
         [ "$t_lower" = "lead" -a "$r_lower" = "leaduseraccess" ] || \
         [ "$t_lower" = "ops" -a "$r_lower" = "productionoperations" ] || \
         [ "$t_lower" = "prodops" -a "$r_lower" = "productionoperations" ] || \
         [ "$t_lower" = "admin" -a "$r_lower" = "administratoraccess" ]; then
        r_match="$r"
        break
      fi
    done

    if [ -n "$r_match" ]; then
      local def_region
      case "$target_sess" in
        smaitik|smaitik-prod|smaitik-obs) def_region="us-east-2" ;;
        *) def_region="ap-south-1" ;;
      esac
      matched_prof=$(_aws_ensure_profile_for_role "$target_sess" "$r_match" "$def_region")
      matched_role="$r_match"
      matched_reg="$def_region"
      matched_sess="$target_sess"
    fi
  fi

  if [ -n "$matched_prof" ]; then
    echo "MATCH|$matched_prof|$matched_role|$matched_reg|${matched_sess:-$target_sess}"
  elif [ -n "$cross_prof" ]; then
    echo "CROSS_MATCH|$cross_prof|$cross_role|$cross_reg|$cross_session"
  else
    echo "NONE|${avail_roles[*]}"
  fi
}

_aws_pick_cluster() {
  local -a clusters=("$@")
  local -a labels=()
  local i
  for i in "${clusters[@]}"; do
    labels+=("$i")
  done
  labels+=("[Abort]")
  clusters+=("__ABORT__")

  local idx=0 total=${#labels[@]} ESC=$'\033'

  tput civis >/dev/tty 2>/dev/null
  trap 'tput cnorm >/dev/tty 2>/dev/null' RETURN INT TERM

  for i in "${!labels[@]}"; do
    [ "$i" -eq "$idx" ] && printf "\e[32m> %s\e[0m\n" "${labels[$i]}" >&2 || printf "  %s\n" "${labels[$i]}" >&2
  done

  while true; do
    IFS= read -rsn1 key
    [[ "$key" == "$ESC" ]] && { IFS= read -rsn2 -t 0.1 seq; key="$ESC$seq"; }
    case "$key" in
      "${ESC}[A"|"k") (( idx = (idx - 1 + total) % total )) ;;
      "${ESC}[B"|"j") (( idx = (idx + 1) % total )) ;;
      "") break ;;
      "q"|$'\x03') tput cnorm >/dev/tty 2>/dev/null; printf "\n" >&2; return 1 ;;
    esac
    printf "\e[%dA" "$total" >&2
    for i in "${!labels[@]}"; do
      [ "$i" -eq "$idx" ] && printf "\e[32m> %s\e[0m\n" "${labels[$i]}" >&2 || printf "  %s\n" "${labels[$i]}" >&2
    done
  done

  tput cnorm >/dev/tty 2>/dev/null
  printf "\n" >&2
  [ "${clusters[$idx]}" = "__ABORT__" ] && return 1
  echo "${clusters[$idx]}"
}

_aws_fetch_kubeconfig() {
  local profile="$1" session="$2" region="$3" role_name="$4" save_global="$5"
  local disp_name
  disp_name=$(_aws_get_display_name "$session")

  if [ -z "$region" ]; then
    case "$session" in
      smaitik|smaitik-prod|smaitik-obs) region="us-east-2" ;;
      *) region="ap-south-1" ;;
    esac
  fi

  local cluster_json cluster_list=()
  cluster_json=$(command aws eks list-clusters --profile "$profile" --region "$region" --output json 2>/dev/null)
  if [ -n "$cluster_json" ]; then
    while IFS= read -r c; do
      [ -n "$c" ] && cluster_list+=("$c")
    done < <(echo "$cluster_json" | grep -o '"[^"]*"' | tr -d '"' | grep -v '^clusters$' 2>/dev/null)
  fi

  local target_cluster=""
  if [ ${#cluster_list[@]} -eq 0 ]; then
    case "$session" in
      smaitik) target_cluster="smaitik-engineering" ;;
      smaitik-prod) target_cluster="smaitik-production" ;;
      smaitik-obs)
        unset KUBECONFIG
        rm -f "$HOME/.aws/last-kubeconfig"
        echo "No EKS clusters found in $region ($disp_name)."
        return 0
        ;;
      *) target_cluster="smaitic-production" ;;
    esac
  elif [ ${#cluster_list[@]} -eq 1 ]; then
    target_cluster="${cluster_list[0]}"
  else
    echo "Select EKS cluster under $disp_name account:"
    echo ""
    target_cluster=$(_aws_pick_cluster "${cluster_list[@]}")
    if [ -z "$target_cluster" ]; then
      echo "Cluster selection skipped. AWS_PROFILE remains active."
      return 0
    fi
  fi

  local kubeconfig_path="$HOME/.kube/config-$session-$profile"
  echo "Fetching kubeconfig for $role_name ($target_cluster in $region)..."
  mkdir -p "$HOME/.kube"

  if command aws eks update-kubeconfig \
      --name "$target_cluster" \
      --region "$region" \
      --profile "$profile" \
      --kubeconfig "$kubeconfig_path" \
      --alias "$role_name" > /dev/null 2>&1; then
    export KUBECONFIG="$kubeconfig_path"
    chmod 600 "$kubeconfig_path"
    mkdir -p "$HOME/.aws"
    echo "$kubeconfig_path" > "$HOME/.aws/last-kubeconfig"
    if [ "$save_global" = "1" ]; then
      echo "$kubeconfig_path" > "$HOME/.aws/default-kubeconfig"
    fi
    echo "Kubeconfig ready: $kubeconfig_path"
    local kctx
    kctx=$(kubectl --kubeconfig "$kubeconfig_path" config current-context 2>/dev/null)
    if kubectl --kubeconfig "$kubeconfig_path" get ns > /dev/null 2>&1; then
      echo "kubectl context: $kctx (cluster reachable)"
    else
      echo "kubectl context: $kctx"
    fi
  else
    echo "Notice: Could not fetch kubeconfig for cluster '$target_cluster' (region: $region)."
  fi
}

_aws_get_session_details() {
  local target_session="$1"
  local config_file="$HOME/.aws/config"
  [ ! -f "$config_file" ] && return 1

  awk -v target="$target_session" '
    function check_block() {
      if (is_target) {
        printf "%s|%s\n", s_url, s_reg
        found = 1
        exit
      }
    }
    /^\[sso-session[ \t]+([^]]+)\]/ {
      check_block()
      match($0, /^\[sso-session[ \t]+([^]]+)\]/, m)
      sname = m[1]
      gsub(/[ \t\r\n]+$/, "", sname)
      is_target = (sname == target)
      s_url = ""
      s_reg = ""
      next
    }
    /^\[/ {
      check_block()
      is_target = 0
      next
    }
    /^[ \t]*sso_start_url[ \t]*=/ {
      if (is_target) {
        split($0, a, "=")
        gsub(/^[ \t]+|[ \t\r\n]+$/, "", a[2])
        s_url = a[2]
      }
    }
    /^[ \t]*sso_region[ \t]*=/ {
      if (is_target) {
        split($0, a, "=")
        gsub(/^[ \t]+|[ \t\r\n]+$/, "", a[2])
        s_reg = a[2]
      }
    }
    END {
      if (!found) check_block()
    }
  ' "$config_file"
}

_aws_get_session_account_id() {
  local target_session="$1"
  local config_file="$HOME/.aws/config"
  [ ! -f "$config_file" ] && return 1

  awk -v target="$target_session" '
    function check_block() {
      if (sess == target && acct ~ /^[0-9]{12}$/) {
        print acct
        found = 1
        exit
      }
    }
    /^\[/ {
      check_block()
      sess = ""
      acct = ""
      next
    }
    /^[ \t]*sso_session[ \t]*=/ {
      split($0, a, "=")
      gsub(/^[ \t]+|[ \t\r\n]+$/, "", a[2])
      sess = a[2]
    }
    /^[ \t]*sso_account_id[ \t]*=/ {
      split($0, a, "=")
      gsub(/^[ \t]+|[ \t\r\n]+$/, "", a[2])
      acct = a[2]
    }
    END {
      if (!found) check_block()
    }
  ' "$config_file"
}

_aws_fetch_dynamic_roles() {
  local session="$1"
  local sess_info s_url s_reg acct_id token
  sess_info=$(_aws_get_session_details "$session")
  s_url=$(echo "$sess_info" | cut -d'|' -f1)
  s_reg=$(echo "$sess_info" | cut -d'|' -f2)
  [ -z "$s_reg" ] && s_reg="ap-south-1"

  local now
  now=$(date -u +%s 2>/dev/null)

  # Check primary cache for sso-session: sha1(session).json
  local s_hash
  s_hash=$(printf "%s" "$session" | tr -d '\r\n' | sha1sum 2>/dev/null | awk '{print $1}')
  local primary_cache="$HOME/.aws/sso/cache/${s_hash}.json"

  if [ -f "$primary_cache" ]; then
    local exp t_val exp_sec
    if command -v jq >/dev/null 2>&1; then
      exp=$(jq -r '.expiresAt // empty' "$primary_cache" 2>/dev/null)
      t_val=$(jq -r '.accessToken // empty' "$primary_cache" 2>/dev/null)
    else
      exp=$(grep -o '"expiresAt":[ ]*"[^"]*"' "$primary_cache" 2>/dev/null | head -n1 | cut -d'"' -f4)
      t_val=$(grep -o '"accessToken":[ ]*"[^"]*"' "$primary_cache" 2>/dev/null | head -n1 | cut -d'"' -f4)
    fi
    if [ -n "$t_val" ]; then
      if [ -n "$exp" ]; then
        exp_sec=$(date -u -d "$exp" +%s 2>/dev/null)
        if [ -z "$exp_sec" ] || [ "$exp_sec" -gt "$now" ]; then
          token="$t_val"
        fi
      else
        token="$t_val"
      fi
    fi
  fi

  # Fallback: search cache files matching startUrl with non-expired token
  if [ -z "$token" ]; then
    local f t_url t_val exp exp_sec
    for f in "$HOME/.aws/sso/cache"/*.json; do
      [ ! -f "$f" ] && continue
      if command -v jq >/dev/null 2>&1; then
        t_url=$(jq -r '.startUrl // empty' "$f" 2>/dev/null)
        t_val=$(jq -r '.accessToken // empty' "$f" 2>/dev/null)
        exp=$(jq -r '.expiresAt // empty' "$f" 2>/dev/null)
      else
        t_url=$(grep -o '"startUrl":[ ]*"[^"]*"' "$f" 2>/dev/null | head -n1 | cut -d'"' -f4)
        t_val=$(grep -o '"accessToken":[ ]*"[^"]*"' "$f" 2>/dev/null | head -n1 | cut -d'"' -f4)
        exp=$(grep -o '"expiresAt":[ ]*"[^"]*"' "$f" 2>/dev/null | head -n1 | cut -d'"' -f4)
      fi
      [ -z "$t_val" ] && continue
      [ -n "$s_url" ] && [ "$t_url" != "$s_url" ] && continue
      if [ -n "$exp" ]; then
        exp_sec=$(date -u -d "$exp" +%s 2>/dev/null)
        [ -n "$exp_sec" ] && [ "$exp_sec" -le "$now" ] && continue
      fi
      token="$t_val"
      break
    done
  fi

  [ -z "$token" ] && return 1

  # Determine Account ID
  acct_id=$(_aws_get_session_account_id "$session")
  if [ -z "$acct_id" ]; then
    local acct_json
    acct_json=$(command aws sso list-accounts --access-token "$token" --region "$s_reg" --output json 2>/dev/null)
    if [ -n "$acct_json" ]; then
      local pat
      case "$session" in
        *obs*) pat="obs" ;;
        *prod*) pat="prod" ;;
        *eng*|*stage*|*smaitik*) pat="eng|stage" ;;
        *lab*) pat="lab" ;;
        *) pat="$session" ;;
      esac
      if command -v jq >/dev/null 2>&1; then
        acct_id=$(echo "$acct_json" | jq -r --arg p "$pat" '.accountList[] | select(.accountName | test($p; "i")) | .accountId' 2>/dev/null | head -n1)
        [ -z "$acct_id" ] && acct_id=$(echo "$acct_json" | jq -r '.accountList[0].accountId // empty' 2>/dev/null)
      else
        acct_id=$(echo "$acct_json" | grep -C2 -i "$pat" 2>/dev/null | grep -o '"accountId":[ ]*"[0-9]*"' | head -n1 | cut -d'"' -f4)
        [ -z "$acct_id" ] && acct_id=$(echo "$acct_json" | grep -o '"accountId":[ ]*"[0-9]*"' | head -n1 | cut -d'"' -f4)
      fi
    fi
  fi

  [ -z "$acct_id" ] && return 1

  local role_json
  role_json=$(command aws sso list-account-roles --access-token "$token" --account-id "$acct_id" --region "$s_reg" --output json 2>/dev/null)
  [ -z "$role_json" ] && return 1

  if command -v jq >/dev/null 2>&1; then
    echo "$role_json" | jq -r '.roleList[].roleName' 2>/dev/null
  else
    echo "$role_json" | grep -o '"roleName":[ ]*"[^"]*"' | cut -d'"' -f4
  fi
}

_aws_ensure_profile_for_role() {
  local session="$1" role_name="$2" region="$3"
  local config_file="$HOME/.aws/config"
  local acct_id
  acct_id=$(_aws_get_session_account_id "$session")

  if [ -z "$region" ]; then
    case "$session" in
      smaitik|smaitik-prod|smaitik-obs) region="us-east-2" ;;
      *) region="ap-south-1" ;;
    esac
  fi

  # Check if a profile with sso_session == session and sso_role_name == role_name already exists
  local existing_prof=""
  local cur_p="" cur_s="" cur_r="" l
  while IFS= read -r l; do
    local clean="${l%$'\r'}"
    if [[ "$clean" =~ ^\[profile[[:space:]]+([^]]+)\]$ ]]; then
      if [ "$cur_s" = "$session" ] && [ "$cur_r" = "$role_name" ] && [ -n "$cur_p" ]; then
        existing_prof="$cur_p"
        break
      fi
      cur_p="${BASH_REMATCH[1]%$'\r'}"
      cur_s=""
      cur_r=""
    elif [[ "$clean" =~ ^sso_session[[:space:]]*=[[:space:]]*(.+)$ ]]; then
      cur_s="${BASH_REMATCH[1]%$'\r'}"
      cur_s="${cur_s#"${cur_s%%[![:space:]]*}"}"
      cur_s="${cur_s%"${cur_s##*[![:space:]]}"}"
    elif [[ "$clean" =~ ^sso_role_name[[:space:]]*=[[:space:]]*(.+)$ ]]; then
      cur_r="${BASH_REMATCH[1]%$'\r'}"
      cur_r="${cur_r#"${cur_r%%[![:space:]]*}"}"
      cur_r="${cur_r%"${cur_r##*[![:space:]]}"}"
    elif [[ "$clean" =~ ^\[.*\]$ ]]; then
      if [ "$cur_s" = "$session" ] && [ "$cur_r" = "$role_name" ] && [ -n "$cur_p" ]; then
        existing_prof="$cur_p"
        break
      fi
      cur_p=""
      cur_s=""
      cur_r=""
    fi
  done < "$config_file"
  if [ -z "$existing_prof" ] && [ "$cur_s" = "$session" ] && [ "$cur_r" = "$role_name" ] && [ -n "$cur_p" ]; then
    existing_prof="$cur_p"
  fi

  if [ -n "$existing_prof" ]; then
    echo "$existing_prof"
    return 0
  fi

  local prof_name="${session}-${role_name}"
  if grep -q "^\[profile[[:space:]]\+${prof_name}\]" "$config_file" 2>/dev/null; then
    echo "$prof_name"
    return 0
  fi

  [ -z "$acct_id" ] && _aws_ensure_account_id "$session"
  acct_id=$(_aws_get_session_account_id "$session")

  {
    echo ""
    echo "[profile $prof_name]"
    echo "sso_session = $session"
    echo "sso_account_id = ${acct_id:-<ACCOUNT_ID>}"
    echo "sso_role_name = $role_name"
    echo "region = $region"
    echo "output = json"
  } >> "$config_file"

  echo "$prof_name"
}

_aws_pick_profile() {
  local target_session="$1"
  local -a role_names=()
  local cur_p="" cur_s="" cur_r="" line

  # 1. Fetch dynamic roles from AWS SSO
  if [ -n "$target_session" ]; then
    while IFS= read -r r; do
      if [ -n "$r" ]; then
        local found=0 ex
        for ex in "${role_names[@]}"; do
          [ "$ex" = "$r" ] && { found=1; break; }
        done
        [ $found -eq 0 ] && role_names+=("$r")
      fi
    done < <(_aws_fetch_dynamic_roles "$target_session" 2>/dev/null)
  fi

  # 2. Add roles configured in ~/.aws/config for this session
  while IFS= read -r line; do
    local clean="${line%$'\r'}"
    if [[ "$clean" =~ ^\[profile[[:space:]]+([^]]+)\]$ ]]; then
      if [ "$cur_s" = "$target_session" ] && [ -n "$cur_r" ]; then
        local found=0 ex
        for ex in "${role_names[@]}"; do
          [ "$ex" = "$cur_r" ] && { found=1; break; }
        done
        [ $found -eq 0 ] && role_names+=("$cur_r")
      fi
      cur_p="${BASH_REMATCH[1]%$'\r'}"
      cur_s=""
      cur_r=""
    elif [[ "$clean" =~ ^sso_session[[:space:]]*=[[:space:]]*(.+)$ ]]; then
      cur_s="${BASH_REMATCH[1]%$'\r'}"
      cur_s="${cur_s#"${cur_s%%[![:space:]]*}"}"
      cur_s="${cur_s%"${cur_s##*[![:space:]]}"}"
    elif [[ "$clean" =~ ^sso_role_name[[:space:]]*=[[:space:]]*(.+)$ ]]; then
      cur_r="${BASH_REMATCH[1]%$'\r'}"
      cur_r="${cur_r#"${cur_r%%[![:space:]]*}"}"
      cur_r="${cur_r%"${cur_r##*[![:space:]]}"}"
    elif [[ "$clean" =~ ^\[.*\]$ ]]; then
      if [ "$cur_s" = "$target_session" ] && [ -n "$cur_r" ]; then
        local found=0 ex
        for ex in "${role_names[@]}"; do
          [ "$ex" = "$cur_r" ] && { found=1; break; }
        done
        [ $found -eq 0 ] && role_names+=("$cur_r")
      fi
      cur_p=""
      cur_s=""
      cur_r=""
    fi
  done < "$HOME/.aws/config"
  if [ "$cur_s" = "$target_session" ] && [ -n "$cur_r" ]; then
    local found=0 ex
    for ex in "${role_names[@]}"; do
      [ "$ex" = "$cur_r" ] && { found=1; break; }
    done
    [ $found -eq 0 ] && role_names+=("$cur_r")
  fi

  if [ ${#role_names[@]} -eq 0 ]; then
    echo "No roles found for session '$target_session'." >&2
    return 1
  fi

  local -a items=() labels=()
  local r
  for r in "${role_names[@]}"; do
    items+=("$r")
    labels+=("$r")
  done
  labels+=("[Abort]")
  items+=("__ABORT__")

  local idx=0 total=${#labels[@]} ESC=$'\033' i
  tput civis >/dev/tty 2>/dev/null
  trap 'tput cnorm >/dev/tty 2>/dev/null' RETURN INT TERM

  for i in "${!labels[@]}"; do
    [ "$i" -eq "$idx" ] && printf "\e[32m> %s\e[0m\n" "${labels[$i]}" >&2 || printf "  %s\n" "${labels[$i]}" >&2
  done

  while true; do
    IFS= read -rsn1 key
    [[ "$key" == "$ESC" ]] && { IFS= read -rsn2 -t 0.1 seq; key="$ESC$seq"; }
    case "$key" in
      "${ESC}[A"|"k") (( idx = (idx - 1 + total) % total )) ;;
      "${ESC}[B"|"j") (( idx = (idx + 1) % total )) ;;
      "") break ;;
      "q"|$'\x03') tput cnorm >/dev/tty 2>/dev/null; printf "\n" >&2; return 1 ;;
    esac
    printf "\e[%dA" "$total" >&2
    for i in "${!labels[@]}"; do
      [ "$i" -eq "$idx" ] && printf "\e[32m> %s\e[0m\n" "${labels[$i]}" >&2 || printf "  %s\n" "${labels[$i]}" >&2
    done
  done

  tput cnorm >/dev/tty 2>/dev/null
  printf "\n" >&2
  if [ "${items[$idx]}" = "__ABORT__" ]; then
    echo "Selection aborted." >&2
    return 1
  fi

  local sel_role="${items[$idx]}"
  local def_region
  case "$target_session" in
    smaitik|smaitik-prod|smaitik-obs) def_region="us-east-2" ;;
    *) def_region="ap-south-1" ;;
  esac
  _aws_ensure_profile_for_role "$target_session" "$sel_role" "$def_region"
  return 0
}

_aws_get_active_sessions() {
  local -a config_sessions=()
  local line clean
  while IFS= read -r line; do
    clean="${line%$'\r'}"
    if [[ "$clean" =~ ^\[sso-session[[:space:]]+([^]]+)\]$ ]]; then
      config_sessions+=("${BASH_REMATCH[1]%$'\r'}")
    fi
  done < "$HOME/.aws/config"

  local now
  now=$(date -u +%s 2>/dev/null)

  local s s_hash cache_file t_exp exp_sec is_active
  for s in "${config_sessions[@]}"; do
    s_hash=$(printf "%s" "$s" | tr -d '\r\n' | sha1sum 2>/dev/null | awk '{print $1}')
    cache_file="$HOME/.aws/sso/cache/${s_hash}.json"
    is_active=0

    if [ -f "$cache_file" ]; then
      t_exp=$(grep -o '"expiresAt":[ ]*"[^"]*"' "$cache_file" 2>/dev/null | head -n1 | cut -d'"' -f4)
      if [ -n "$t_exp" ]; then
        exp_sec=$(date -u -d "$t_exp" +%s 2>/dev/null)
        if [ -n "$exp_sec" ] && [ "$exp_sec" -gt "$now" ]; then
          is_active=1
        fi
      fi
    fi

    if [ $is_active -eq 0 ]; then
      local s_info s_url f t_url
      s_info=$(_aws_get_session_details "$s")
      s_url=$(echo "$s_info" | cut -d'|' -f1)
      if [ -n "$s_url" ]; then
        for f in "$HOME/.aws/sso/cache"/*.json; do
          [ ! -f "$f" ] && continue
          t_url=$(grep -o '"startUrl":[ ]*"[^"]*"' "$f" 2>/dev/null | head -n1 | cut -d'"' -f4)
          [ "$t_url" != "$s_url" ] && continue
          t_exp=$(grep -o '"expiresAt":[ ]*"[^"]*"' "$f" 2>/dev/null | head -n1 | cut -d'"' -f4)
          if [ -n "$t_exp" ]; then
            exp_sec=$(date -u -d "$t_exp" +%s 2>/dev/null)
            if [ -n "$exp_sec" ] && [ "$exp_sec" -gt "$now" ]; then
              is_active=1
              break
            fi
          fi
        done
      fi
    fi

    if [ $is_active -eq 1 ]; then
      echo "$s"
    fi
  done
}

_aws_pick_logout_session() {
  local -a sessions=()
  local -a labels=()
  local s

  while IFS= read -r s; do
    [ -n "$s" ] && sessions+=("$s")
  done < <(_aws_get_active_sessions)

  if [ ${#sessions[@]} -eq 0 ]; then
    echo "Not logged into any SSO session." >&2
    return 1
  fi

  for s in "${sessions[@]}"; do
    labels+=("$(_aws_get_display_name "$s")")
  done

  labels+=("[Abort]")
  sessions+=("__ABORT__")

  local idx=0 total=${#labels[@]}
  local ESC=$'\033'

  tput civis >/dev/tty 2>/dev/null
  trap 'tput cnorm >/dev/tty 2>/dev/null' RETURN INT TERM

  local i
  for i in "${!labels[@]}"; do
    if [ "$i" -eq "$idx" ]; then
      printf "\e[32m> %s\e[0m\n" "${labels[$i]}" >&2
    else
      printf "  %s\n" "${labels[$i]}" >&2
    fi
  done

  while true; do
    IFS= read -rsn1 key
    if [[ "$key" == "$ESC" ]]; then
      IFS= read -rsn2 -t 0.1 seq
      key="$ESC$seq"
    fi
    case "$key" in
      "${ESC}[A"|"k")
        (( idx = (idx - 1 + total) % total ))
        ;;
      "${ESC}[B"|"j")
        (( idx = (idx + 1) % total ))
        ;;
      "")
        break
        ;;
      "q"|$'\x03')
        tput cnorm >/dev/tty 2>/dev/null
        printf "\n" >&2
        return 1
        ;;
    esac
    printf "\e[%dA" "$total" >&2
    for i in "${!labels[@]}"; do
      if [ "$i" -eq "$idx" ]; then
        printf "\e[32m> %s\e[0m\n" "${labels[$i]}" >&2
      else
        printf "  %s\n" "${labels[$i]}" >&2
      fi
    done
  done

  tput cnorm >/dev/tty 2>/dev/null
  printf "\n" >&2
  if [ "${sessions[$idx]}" = "__ABORT__" ]; then
    echo "Logout aborted." >&2
    return 1
  fi
  echo "${sessions[$idx]}"
}

_aws_sso_login() {
  local sess="$1"
  local status=0
  printf '\e[?1004l' 2>/dev/null
  PYTHONUNBUFFERED=1 command aws sso login --sso-session "$sess" 2>&1 | while IFS= read -r line; do
    if [[ "$line" =~ ^gio: ]]; then
      continue
    elif [[ "$line" =~ (https?://[^[:space:]]+) ]]; then
      local url="${BASH_REMATCH[1]}"
      local colored_url=$'\e[1;4;36m'"$url"$'\e[0m'
      printf "%s\n" "${line/"$url"/"$colored_url"}"
    else
      printf "%s\n" "$line"
    fi
  done
  status="${PIPESTATUS[0]}"
  printf '\e[?1004l' 2>/dev/null
  return "$status"
}

_aws_apply_profile() {
  local prof="$1" sess="$2" reg="$3" role_name="$4" save_global="$5"
  local disp_name
  disp_name=$(_aws_get_display_name "$sess")

  export AWS_PROFILE="$prof"
  echo "Verifying credentials for $role_name ($disp_name)..."
  local identity
  identity=$(command aws sts get-caller-identity --output json 2>&1)
  if [ $? -ne 0 ]; then
    echo "Session check failed or expired for $disp_name. Logging in..."
    if _aws_sso_login "$sess"; then
      identity=$(command aws sts get-caller-identity --output json 2>&1)
      if [ $? -ne 0 ]; then
        echo "Authentication failed after login."
        return 1
      fi
    else
      echo "SSO login failed for $disp_name."
      return 1
    fi
  fi

  local role=$(echo "$identity" | grep -o '"Arn":[^,]*' | sed 's/.*assumed-role\///;s/".*//')
  echo "Switched to: $disp_name ($role_name)"
  echo "Role: $role"

  mkdir -p "$HOME/.aws"
  echo "$prof" > "$HOME/.aws/last-profile"
  echo "$sess" > "$HOME/.aws/last-session"
  if [ "$save_global" = "1" ]; then
    echo "$prof" > "$HOME/.aws/default-profile"
  fi

  _aws_fetch_kubeconfig "$prof" "$sess" "$reg" "$role_name" "$save_global"
  return 0
}

aws() {
  case "$1" in
    login)
      shift
      local session="$1"
      local opt_role="$2"
      shift 2 2>/dev/null || shift 1 2>/dev/null || true
      local resolved_s
      resolved_s=$(_aws_resolve_session "$session")
      [ -n "$resolved_s" ] && session="$resolved_s"
      if [ -z "$session" ]; then
        session=$(_aws_pick_session) || return 1
        session="${session%$'\r'}"
      fi
      _aws_ensure_account_id "$session" || return 1
      echo "Logging into SSO session: $session"
      if _aws_sso_login "$session"; then
        echo "Login successful for session: $session"
        echo "$session" > "$HOME/.aws/last-session"
        echo ""
        if [ -n "$opt_role" ]; then
          aws switch "$session" "$opt_role"
        else
          local disp_name
          disp_name=$(_aws_get_display_name "$session")
          echo "Select role under $disp_name account:"
          echo ""
          local selected_prof
          if selected_prof=$(_aws_pick_profile "$session"); then
            selected_prof="${selected_prof%$'\r'}"
            if [ -n "$selected_prof" ]; then
              local p_info role_display reg
              p_info=$(_aws_get_profile_info "$selected_prof")
              role_display=$(echo "$p_info" | cut -d'|' -f2)
              reg=$(echo "$p_info" | cut -d'|' -f3)
              [ -z "$role_display" ] && role_display="$selected_prof"
              _aws_apply_profile "$selected_prof" "$session" "$reg" "$role_display" 0
            fi
          else
            echo "No role selected. SSO session is active. Run 'aws switch' when ready."
          fi
        fi
      else
        echo "Login failed. Check session name or network."
        return 1
      fi
      ;;

    logout)
      shift
      local target="$*"
      if [ "$target" = "-a" ] || [ "$target" = "--all" ] || [ "$target" = "all" ]; then
        local confirm=""
        echo -e -n "\e[33m[WARN]\e[0m Wipe all AWS SSO sessions, cached credentials, and kubeconfigs? [y/N]: " >&2
        read -r confirm </dev/tty
        case "$confirm" in
          [yY]|[yY][eE][sS])
            command aws sso logout 2>/dev/null
            rm -f "$HOME/.aws/sso/cache"/*.json 2>/dev/null
            rm -f "$HOME/.aws/cli/cache"/*.json 2>/dev/null
            rm -f "$HOME/.kube/config-"* 2>/dev/null
            rm -f "$HOME/.aws/last-"* "$HOME/.aws/default-"* 2>/dev/null
            unset AWS_PROFILE KUBECONFIG AWS_DEFAULT_PROFILE AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN AWS_SECURITY_TOKEN
            _aws_last_synced_profile=""
            printf '\e[?1004l' 2>/dev/null
            echo -e "\e[32m[OK]\e[0m Successfully wiped all AWS sessions, profiles, and kubeconfigs."
            return 0
            ;;
          *)
            echo "Aborted."
            return 0
            ;;
        esac
      fi

      local session=""

      if [ -n "$target" ]; then
        local resolved_s
        resolved_s=$(_aws_resolve_session "$target")
        [ -n "$resolved_s" ] && session="$resolved_s" || session="$target"
      else
        session=$(_aws_pick_logout_session) || return 0
        session="${session%$'\r'}"
      fi

      if [ "$session" = "__ABORT__" ] || [ -z "$session" ]; then
        echo "Logout aborted."
        return 0
      fi

      local _disp
      _disp=$(_aws_get_display_name "$session")
      echo "Logging out of SSO session: $_disp"

      # 1. AWS CLI native logout
      command aws sso logout --sso-session "$session" 2>/dev/null

      # 2. Invalidate session cache and matching startUrl cache
      local s_hash
      s_hash=$(printf "%s" "$session" | tr -d '\r\n' | sha1sum 2>/dev/null | awk '{print $1}')
      if [ -n "$s_hash" ]; then
        rm -f "$HOME/.aws/sso/cache/${s_hash}.json"
      fi

      local sess_info s_url
      sess_info=$(_aws_get_session_details "$session")
      s_url=$(echo "$sess_info" | cut -d'|' -f1)
      if [ -n "$s_url" ]; then
        local f t_url
        for f in "$HOME/.aws/sso/cache"/*.json; do
          [ ! -f "$f" ] && continue
          t_url=$(grep -o '"startUrl":[ ]*"[^"]*"' "$f" 2>/dev/null | head -n1 | cut -d'"' -f4)
          if [ "$t_url" = "$s_url" ]; then
            rm -f "$f"
          fi
        done
      fi

      # 3. Wipe STS temporary credential cache so credentials don't linger
      rm -f "$HOME/.aws/cli/cache"/*.json 2>/dev/null

      # 4. Remove session kubeconfigs
      rm -f "$HOME/.kube/config-${session}-"*

      # 5. Clear environment variables if active profile belonged to this session
      local clear_env=0
      if [ -n "$AWS_PROFILE" ]; then
        local cur_tab_sess
        cur_tab_sess=$(_aws_get_profile_info "$AWS_PROFILE" | cut -d'|' -f1)
        if [ "$cur_tab_sess" = "$session" ]; then
          clear_env=1
        fi
      fi
      if [ $clear_env -eq 1 ]; then
        unset AWS_PROFILE KUBECONFIG AWS_DEFAULT_PROFILE
        rm -f "$HOME/.aws/last-profile" "$HOME/.aws/last-kubeconfig"
      fi

      # 6. Check default profile
      local def_prof
      def_prof=$(cat "$HOME/.aws/default-profile" 2>/dev/null | tr -d $'\r\n')
      if [ -n "$def_prof" ]; then
        local def_sess
        def_sess=$(_aws_get_profile_info "$def_prof" | cut -d'|' -f1)
        if [ "$def_sess" = "$session" ]; then
          rm -f "$HOME/.aws/default-profile" "$HOME/.aws/default-kubeconfig"
        fi
      fi

      # 7. Update last session
      local last_s
      last_s=$(cat "$HOME/.aws/last-session" 2>/dev/null | tr -d $'\r\n')
      if [ "$last_s" = "$session" ]; then
        local remaining_sess
        remaining_sess=$(_aws_get_active_sessions | head -n1)
        if [ -n "$remaining_sess" ]; then
          echo "$remaining_sess" > "$HOME/.aws/last-session"
        else
          rm -f "$HOME/.aws/last-session"
        fi
      fi

      _aws_last_synced_profile=""
      printf '\e[?1004l' 2>/dev/null
      echo "Logout successful for: $_disp"
      return 0
      ;;

    set-account|account)
      local session="$2"
      if [ -z "$session" ]; then
        session=$(_aws_pick_session) || return 1
        session="${session%$'\r'}"
      fi
      local disp_name
      disp_name=$(_aws_get_display_name "$session")
      local config_file="$HOME/.aws/config"
      [ ! -f "$config_file" ] && { echo "Error: ~/.aws/config not found" >&2; return 1; }

      local cur_acct="" cur_profile="" cur_session="" line
      while IFS= read -r line; do
        local clean="${line%$'\r'}"
        if [[ "$clean" =~ ^\[profile[[:space:]]+([^]]+)\]$ ]]; then
          cur_profile="${BASH_REMATCH[1]%$'\r'}"
          cur_session=""
        elif [[ "$clean" =~ ^sso_session[[:space:]]*=[[:space:]]*(.+)$ ]]; then
          cur_session="${BASH_REMATCH[1]%$'\r'}"
          cur_session="${cur_session#"${cur_session%%[![:space:]]*}"}"
          cur_session="${cur_session%"${cur_session##*[![:space:]]}"}"
        elif [[ "$clean" =~ ^sso_account_id[[:space:]]*=[[:space:]]*(.+)$ ]]; then
          local val="${BASH_REMATCH[1]%$'\r'}"
          val="${val#"${val%%[![:space:]]*}"}"
          val="${val%"${val##*[![:space:]]}"}"
          if [ "$cur_session" = "$session" ] && [[ "$val" =~ ^[0-9]{12}$ ]]; then
            cur_acct="$val"
            break
          fi
        elif [[ "$clean" =~ ^\[.*\]$ ]]; then
          cur_profile=""
          cur_session=""
        fi
      done < "$config_file"

      echo "[AWS]: Configure Account ID for $disp_name"
      if [ -n "$cur_acct" ]; then
        echo "Current Account ID: $cur_acct"
      else
        echo "Current Account ID: Not configured"
      fi
      echo -e -n "Enter new 12-digit AWS Account ID: "
      read -r acct_id </dev/tty
      acct_id=$(echo "$acct_id" | tr -d ' \r\n')

      if [[ ! "$acct_id" =~ ^[0-9]{12}$ ]]; then
        echo "Invalid Account ID (must be exactly 12 numeric digits). Cancelled." >&2
        return 1
      fi

      local tmp_file="${config_file}.tmp"
      awk -v target_sess="$session" -v new_acct="$acct_id" '
        function flush_block() {
          if (block != "") {
            if (is_profile && block_sess == target_sess) {
              if (has_acct) {
                sub(/sso_account_id[ \t]*=[ \t]*[^\r\n]+/, "sso_account_id = " new_acct, block)
              } else {
                block = block "\nsso_account_id = " new_acct
              }
            }
            printf "%s", block
            block = ""
          }
        }
        /^\[/ {
          flush_block()
          is_profile = ($0 ~ /^\[profile /)
          block_sess = ""
          has_acct = 0
          block = $0 "\n"
          next
        }
        {
          if ($0 ~ /^[ \t]*sso_session[ \t]*=/) {
            split($0, a, "=")
            gsub(/^[ \t]+|[ \t\r]+$/, "", a[2])
            block_sess = a[2]
          }
          if ($0 ~ /^[ \t]*sso_account_id[ \t]*=/) {
            has_acct = 1
          }
          block = block $0 "\n"
        }
        END { flush_block() }
      ' "$config_file" > "$tmp_file" && mv "$tmp_file" "$config_file"

      echo -e "\e[32m[OK]\e[0m Updated Account ID to $acct_id for $disp_name in ~/.aws/config\n"
      ;;

    use|switch)
      local save_global=0
      shift
      if [ "$1" = "-g" ] || [ "$1" = "--global" ] || [ "$1" = "--default" ]; then
        save_global=1
        shift
      fi

      local target="$1"
      local opt_role="$2"

      if [ "$target" = "clear" ]; then
        unset AWS_PROFILE
        unset KUBECONFIG
        if [ "$save_global" = "1" ]; then
          rm -f "$HOME/.aws/default-profile" "$HOME/.aws/default-kubeconfig"
          rm -f "$HOME/.aws/last-profile" "$HOME/.aws/last-kubeconfig"
          echo "Cleared active tab and default configuration."
        else
          echo "AWS_PROFILE and KUBECONFIG cleared in current tab."
        fi
        return 0
      fi

      local tab_sess=""
      if [ -n "$AWS_PROFILE" ]; then
        local p_info
        p_info=$(_aws_get_profile_info "$AWS_PROFILE")
        tab_sess=$(echo "$p_info" | cut -d'|' -f1)
      fi
      [ -z "$tab_sess" ] && tab_sess=$(cat "$HOME/.aws/last-session" 2>/dev/null | tr -d $'\r')

      if [ -z "$target" ]; then
        local choice
        choice=$(_aws_pick_switch_type) || return 0
        if [ "$choice" = "__ABORT__" ] || [ -z "$choice" ]; then
          echo "Switch aborted."
          return 0
        fi
        target="$choice"
      fi

      if [ "$target" = "profile" ]; then
        local target_sess="$opt_role"
        if [ -z "$target_sess" ]; then
          target_sess=$(_aws_pick_session) || return 0
          target_sess="${target_sess%$'\r'}"
        else
          local resolved_s
          resolved_s=$(_aws_resolve_session "$target_sess")
          [ -n "$resolved_s" ] && target_sess="$resolved_s"
        fi
        [ -z "$target_sess" ] && return 0
        target="$target_sess"
        opt_role=""
      elif [ "$target" = "access" ]; then
        if [ -z "$tab_sess" ]; then
          echo "No active AWS session in this terminal. Run 'aws switch profile' first." >&2
          return 1
        fi
        local role_target="$opt_role"
        if [ -z "$role_target" ]; then
          local disp_name
          disp_name=$(_aws_get_display_name "$tab_sess")
          echo "Select role under $disp_name account:"
          echo ""
          role_target=$(_aws_pick_profile "$tab_sess") || return 0
        fi
        [ -z "$role_target" ] && return 0

        local res status_code m_prof m_role m_reg
        res=$(_aws_resolve_profile "$role_target" "$tab_sess")
        status_code=$(echo "$res" | cut -d'|' -f1)
        if [ "$status_code" = "MATCH" ] || [ "$status_code" = "CROSS_MATCH" ]; then
          m_prof=$(echo "$res" | cut -d'|' -f2)
          m_role=$(echo "$res" | cut -d'|' -f3)
          m_reg=$(echo "$res" | cut -d'|' -f4)
          _aws_apply_profile "$m_prof" "$tab_sess" "$m_reg" "$m_role" "$save_global"
          return $?
        else
          echo "Error: Unknown role '$role_target' under $(_aws_get_display_name "$tab_sess")." >&2
          return 1
        fi
      fi


      local resolved_sess
      resolved_sess=$(_aws_resolve_session "$target")
      if [ -z "$resolved_sess" ] && [ -n "$opt_role" ]; then
        resolved_sess=$(_aws_resolve_session "$target" "$opt_role")
        if [ -n "$resolved_sess" ]; then
          # Target was a multi-word phrase like "smaitic venture engineering" or "svpl obs"
          opt_role=""
        fi
      fi
      if [ -n "$resolved_sess" ]; then
        local disp_name
        disp_name=$(_aws_get_display_name "$resolved_sess")
        echo "[AWS]: $disp_name"

        if [ -n "$opt_role" ]; then
          local res status_code m_prof m_role m_reg
          res=$(_aws_resolve_profile "$opt_role" "$resolved_sess")
          status_code=$(echo "$res" | cut -d'|' -f1)
          if [ "$status_code" = "MATCH" ] || [ "$status_code" = "CROSS_MATCH" ]; then
            m_prof=$(echo "$res" | cut -d'|' -f2)
            m_role=$(echo "$res" | cut -d'|' -f3)
            m_reg=$(echo "$res" | cut -d'|' -f4)
            _aws_apply_profile "$m_prof" "$resolved_sess" "$m_reg" "$m_role" "$save_global"
            return $?
          else
            echo "Error: Unknown role '$opt_role' under $disp_name."
            return 1
          fi
        else
          echo "Select role under $disp_name account:"
          echo ""
          local selected
          selected=$(_aws_pick_profile "$resolved_sess") || return 1
          selected="${selected%$'\r'}"
          local prof_info role_display reg
          prof_info=$(_aws_get_profile_info "$selected")
          role_display=$(echo "$prof_info" | cut -d'|' -f2)
          reg=$(echo "$prof_info" | cut -d'|' -f3)
          [ -z "$role_display" ] && role_display="$selected"
          _aws_apply_profile "$selected" "$resolved_sess" "$reg" "$role_display" "$save_global"
          return $?
        fi
      fi

      local res status_code m_prof m_role m_reg m_sess
      res=$(_aws_resolve_profile "$target" "$tab_sess")
      status_code=$(echo "$res" | cut -d'|' -f1)

      if [ "$status_code" = "MATCH" ]; then
        m_prof=$(echo "$res" | cut -d'|' -f2)
        m_role=$(echo "$res" | cut -d'|' -f3)
        m_reg=$(echo "$res" | cut -d'|' -f4)
        m_sess=$(echo "$res" | cut -d'|' -f5)
        [ -z "$m_sess" ] && m_sess="$tab_sess"
        _aws_apply_profile "$m_prof" "$m_sess" "$m_reg" "$m_role" "$save_global"
        return $?
      elif [ "$status_code" = "CROSS_MATCH" ]; then
        m_prof=$(echo "$res" | cut -d'|' -f2)
        m_role=$(echo "$res" | cut -d'|' -f3)
        m_reg=$(echo "$res" | cut -d'|' -f4)
        m_sess=$(echo "$res" | cut -d'|' -f5)
        _aws_apply_profile "$m_prof" "$m_sess" "$m_reg" "$m_role" "$save_global"
        return $?
      else
        local avail=$(echo "$res" | cut -d'|' -f2)
        echo "Error: Unknown role or account '$target'."
        [ -n "$avail" ] && echo "Available roles: $avail"
        return 1
      fi
      ;;

    default|set-default)
      shift
      local target="$1"
      local opt_role="$2"
      if [ -z "$target" ]; then
        local def_prof def_kcfg
        def_prof=$(cat "$HOME/.aws/default-profile" 2>/dev/null | tr -d $'\r')
        def_kcfg=$(cat "$HOME/.aws/default-kubeconfig" 2>/dev/null | tr -d $'\r')
        if [ -n "$def_prof" ]; then
          echo "Current default profile for new tabs: $def_prof"
          [ -n "$def_kcfg" ] && echo "Default kubeconfig: $def_kcfg"
        else
          echo "No default profile set. New tabs fall back to last-profile."
        fi
        echo "To set a new default, run: aws default <eng|prod|session|role>"
        return 0
      fi
      aws switch -g "$target" "$opt_role"
      ;;

    status)
      local _last_sess
      _last_sess=$(cat "$HOME/.aws/last-session" 2>/dev/null | tr -d $'\r')

      if [ -z "$AWS_PROFILE" ]; then
        if [ -n "$_last_sess" ]; then
          local _acct_name=$(_aws_get_display_name "$_last_sess")
          echo "[AWS]: $_acct_name"
          echo "Status: No role selected. Run: aws switch"
        else
          echo "Status: Not logged in. Run: aws login"
        fi
        return 1
      fi

      local prof_info sess role_name
      prof_info=$(_aws_get_profile_info "$AWS_PROFILE")
      sess=$(echo "$prof_info" | cut -d'|' -f1)
      role_name=$(echo "$prof_info" | cut -d'|' -f2)
      [ -z "$sess" ] && sess="$_last_sess"
      if [ -n "$sess" ]; then
        local _acct_name=$(_aws_get_display_name "$sess")
        echo "[AWS]: $_acct_name"
      fi
      [ -n "$role_name" ] && echo "Role: $role_name"

      local identity
      identity=$(command aws sts get-caller-identity --output json 2>&1)
      if [ $? -eq 0 ]; then
        echo "$identity"
      else
        echo "Status: Session expired or invalid. Run: aws login"
        return 1
      fi

      local cache_file expires_at=""
      cache_file=$(ls -t "$HOME/.aws/sso/cache"/*.json 2>/dev/null | head -n 1)
      if [ -n "$cache_file" ] && [ -f "$cache_file" ]; then
        if command -v jq >/dev/null 2>&1; then
          expires_at=$(jq -r '.expiresAt // empty' "$cache_file" 2>/dev/null)
        fi
        if [ -z "$expires_at" ]; then
          expires_at=$(grep -o '"expiresAt":[ ]*"[^"]*"' "$cache_file" 2>/dev/null | head -n 1 | cut -d '"' -f 4)
        fi
      fi

      if [ -n "$expires_at" ]; then
        local expire_epoch current_epoch
        expire_epoch=$(date -u -d "$expires_at" +%s 2>/dev/null)
        current_epoch=$(date -u +%s 2>/dev/null)
        if [ -n "$expire_epoch" ] && [ -n "$current_epoch" ]; then
          local diff_mins=$(( (expire_epoch - current_epoch) / 60 ))
          if [ $diff_mins -le 0 ]; then
            echo "SSO token expired. Run: aws login"
          elif [ $diff_mins -lt 30 ]; then
            echo "SSO token expires in $diff_mins minutes. Consider running: aws login soon."
          else
            echo "SSO token valid for $diff_mins more minutes."
          fi
        else
          echo "Could not determine token expiry."
        fi
      else
        echo "Could not determine token expiry."
      fi

      if [ -n "$KUBECONFIG" ]; then
        echo "Current KUBECONFIG: $KUBECONFIG"
        kubectl config current-context 2>&1
      else
        echo "No KUBECONFIG set."
      fi
      ;;

    menu)
      echo "aws switch profile [target] - Switch account/environment in current tab"
      echo "aws switch access [role]    - Switch role/permissions in current account"
      echo "aws switch [target]         - Interactive switch (profile, access, or direct target)"
      echo "aws default [target]        - Set or view default account/role for newly opened tabs"
      echo "aws-stage [role]           -  Shortcut: switch current tab to Smaitic Venture Stage"
      echo "aws-obs [role]             -  Shortcut: switch current tab to Smaitic Venture Observability"
      echo "aws-prod [role]            -  Shortcut: switch current tab to Smaitic Venture Prod"
      echo "aws login [session]        -  Log into SSO (interactive selector if omitted)."
      echo "aws logout [-a|session]    -  Log out of SSO session (-a to wipe all)."
      echo "aws switch clear           -  Unset AWS_PROFILE and KUBECONFIG."
      echo "aws set-account            -  Update AWS Account ID for an SSO session."
      echo "aws status                 -  Show active account, role, and token status."
      echo "aws menu                   -  Show this list."
      echo "aws <command>              -  Passes through to native AWS CLI."
      ;;

    *)
      command aws "$@"
      ;;
  esac
}

if command -v aws_completer &> /dev/null; then
  complete -C "$(command -v aws_completer)" aws
fi

if [ -z "$AWS_PROFILE" ]; then
  _target_prof=""
  _last_sess=$(cat "$HOME/.aws/last-session" 2>/dev/null | tr -d $'\r')
  _last_prof=$(cat "$HOME/.aws/last-profile" 2>/dev/null | tr -d $'\r')

  if [ -n "$_last_prof" ]; then
    p_info=$(_aws_get_profile_info "$_last_prof")
    prof_sess=$(echo "$p_info" | cut -d'|' -f1)
    if [ -z "$_last_sess" ] || [ "$prof_sess" = "$_last_sess" ]; then
      _target_prof="$_last_prof"
    fi
  fi

  if [ -z "$_target_prof" ] && [ -n "$_last_sess" ]; then
    cur_p=""
    cur_s=""
    while IFS= read -r l; do
      clean="${l%$'\r'}"
      if [[ "$clean" =~ ^\[profile[[:space:]]+([^]]+)\]$ ]]; then
        cur_p="${BASH_REMATCH[1]%$'\r'}"
        cur_s=""
      elif [[ "$clean" =~ ^sso_session[[:space:]]*=[[:space:]]*(.+)$ ]]; then
        cur_s="${BASH_REMATCH[1]%$'\r'}"
        cur_s="${cur_s#"${cur_s%%[![:space:]]*}"}"
        cur_s="${cur_s%"${cur_s##*[![:space:]]}"}"
        if [ "$cur_s" = "$_last_sess" ] && [ -n "$cur_p" ]; then
          _target_prof="$cur_p"
          break
        fi
      fi
    done < "$HOME/.aws/config"
  fi

  [ -z "$_target_prof" ] && _target_prof=$(cat "$HOME/.aws/default-profile" 2>/dev/null | tr -d $'\r')

  if [ -n "$_target_prof" ]; then
    export AWS_PROFILE="$_target_prof"
    echo "$_target_prof" > "$HOME/.aws/last-profile" 2>/dev/null
  fi
  unset _last_prof _target_prof _last_sess p_info prof_sess cur_p cur_s l clean
fi

if [ -z "$KUBECONFIG" ]; then
  _target_kcfg=""
  if [ -s "$HOME/.aws/last-kubeconfig" ]; then
    _last_kcfg=$(cat "$HOME/.aws/last-kubeconfig" 2>/dev/null | tr -d $'\r')
    if [ -f "$_last_kcfg" ] && [ -n "$AWS_PROFILE" ] && [[ "$_last_kcfg" == *"$AWS_PROFILE"* ]]; then
      _target_kcfg="$_last_kcfg"
    fi
  fi

  if [ -z "$_target_kcfg" ] && [ -n "$AWS_PROFILE" ]; then
    p_info=$(_aws_get_profile_info "$AWS_PROFILE")
    sess=$(echo "$p_info" | cut -d'|' -f1)
    candidate="$HOME/.kube/config-$sess-$AWS_PROFILE"
    if [ -f "$candidate" ]; then
      _target_kcfg="$candidate"
    fi
    unset p_info sess candidate
  fi

  [ -z "$_target_kcfg" ] && _target_kcfg=$(cat "$HOME/.aws/default-kubeconfig" 2>/dev/null | tr -d $'\r')

  if [ -n "$_target_kcfg" ] && [ -f "$_target_kcfg" ]; then
    export KUBECONFIG="$_target_kcfg"
    echo "$_target_kcfg" > "$HOME/.aws/last-kubeconfig" 2>/dev/null
  fi
  unset _last_kcfg _target_kcfg
fi

_aws_last_synced_profile=""
_aws_sync_last_state() {
  if [ -n "$AWS_PROFILE" ]; then
    if [ "$AWS_PROFILE" != "$_aws_last_synced_profile" ]; then
      _aws_last_synced_profile="$AWS_PROFILE"
      echo "$AWS_PROFILE" > "$HOME/.aws/last-profile" 2>/dev/null
      local p_info sess
      p_info=$(_aws_get_profile_info "$AWS_PROFILE")
      sess=$(echo "$p_info" | cut -d'|' -f1)
      [ -n "$sess" ] && echo "$sess" > "$HOME/.aws/last-session" 2>/dev/null
      if [ -n "$KUBECONFIG" ]; then
        echo "$KUBECONFIG" > "$HOME/.aws/last-kubeconfig" 2>/dev/null
      fi
    fi
  fi
}

# Disable xterm focus tracking to eliminate stray [O and [I escape characters
printf '\e[?1004l' 2>/dev/null

if [[ ! "$PROMPT_COMMAND" =~ _aws_sync_last_state ]]; then
  PROMPT_COMMAND="_aws_sync_last_state${PROMPT_COMMAND:+; $PROMPT_COMMAND}"
fi

aws-stage() { aws use stage "$@"; }
aws-eng() { aws use eng "$@"; }
aws-obs() { aws use obs "$@"; }
aws-prod() { aws use prod "$@"; }
aws-labs() { aws use labs "$@"; }
