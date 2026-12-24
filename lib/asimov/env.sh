#!/usr/bin/env bash
# shellcheck shell=bash
#
# Tools let you move their caches with environment variables (CARGO_HOME,
# OLLAMA_MODELS, XDG_DATA_HOME, …). Those are usually set in a shell startup file,
# which a scheduled run never sees. [env] source picks where it gets them from:
#
#   saved   (default) a run from a terminal writes them down for the other runs
#   shell   every run asks the login shell
#   off     only the built-in locations
#
# Only the variables named in data/env-dirs.tsv are read or written down.

# Seconds the login shell gets to answer. Overridable for the tests.
readonly ASIMOV_SHELL_TIMEOUT="${ASIMOV_SHELL_TIMEOUT:-10}"

# Print the login shell's environment, one NAME=value per line, without values that
# hold a newline. Returns 1 when there is no shell or it does not answer in time.
#
# The markers set the environment apart from whatever the startup files print, and
# reading stops at the second one: a background process that a startup file leaves
# behind keeps the pipe open. perl does the waiting, because macOS has no `timeout`.
# setsid keeps an interactive shell away from the terminal of this run.
login_shell_env() {
    local shell="${SHELL:-}"
    [[ -n "$shell" && -x "$shell" ]] || return 1
    # Interactive as well as login: many people export these in .zshrc.
    # shellcheck disable=SC2016  # perl's variables, not the shell's
    /usr/bin/perl -e '
        use POSIX ();
        my $timeout = shift;
        my $pid = open(my $out, "-|");
        defined $pid or exit 1;
        if (!$pid) { POSIX::setsid(); exec @ARGV; POSIX::_exit(127); }
        $SIG{ALRM} = sub { kill "KILL", -$pid; POSIX::_exit(1); };
        alarm $timeout;
        $/ = "\0";
        my ($markers, @env) = (0);
        while ($markers < 2 && defined(my $record = <$out>)) {
            chomp $record;
            if ($record eq "__ASIMOV_ENV__") { $markers++; }
            elsif ($markers && $record =~ /=/ && $record !~ /\n/) { push @env, $record; }
        }
        POSIX::_exit(1) if $markers < 2;
        $| = 1;
        print "$_\n" for @env;
        POSIX::_exit(0);  # a plain exit waits for the shell
    ' "$ASIMOV_SHELL_TIMEOUT" "$shell" -lic \
        'printf "\0__ASIMOV_ENV__\0"; /usr/bin/env -0; printf "\0__ASIMOV_ENV__\0"' \
        </dev/null 2>/dev/null
}

# True when a person started this run, so its environment is the one to remember.
# Never under sudo, which starts with the variables stripped.
# ASIMOV_INTERACTIVE=0 or 1 overrides the terminal check, for the tests.
env_is_interactive() {
    [[ -z "${SUDO_USER:-}" ]] || return 1
    if [[ -n "${ASIMOV_INTERACTIVE:-}" ]]; then
        [[ "$ASIMOV_INTERACTIVE" == 1 ]]
        return
    fi
    [[ -t 1 ]]
}

# Print the distinct variable names of data/env-dirs.tsv.
env_dir_variables() {
    awk -F'\t' '!/^#/ && NF && !seen[$1]++ { print $1 }' "${ASIMOV_DATA}/env-dirs.tsv"
}

# True when $1 is safe to exclude as a whole: an absolute path that is neither the
# home folder nor anything above it. XDG_CACHE_HOME="$HOME" must not take the
# whole home folder out of the backups. Compared with -ef, not as text: a symlink,
# "//" or another letter case can name the same folder.
is_safe_env_dir() {
    local dir="$1" above="${ASIMOV_ROOT%/}"
    [[ "$dir" == /* && "$dir" != *$'\n'* ]] || return 1
    while [[ -n "$above" ]]; do
        [[ "$dir" -ef "$above" ]] && return 1
        above="${above%/*}"
    done
    [[ ! "$dir" -ef / ]]
}

# Print "NAME=value" for each listed variable set in this process.
current_env_records() {
    local var
    while IFS= read -r var; do
        [[ -n "${!var:-}" && "${!var}" != *$'\n'* ]] && printf '%s=%s\n' "$var" "${!var}"
    done < <(env_dir_variables)
    return 0
}

# Print the NAME=value records to use, the winning one first. Returns 1 when the
# login shell was asked and did not answer.
env_records() {
    if [[ "$ASIMOV_CONFIG_ENV_SOURCE" == shell ]]; then
        login_shell_env
        return
    fi

    current_env_records
    # A run from a terminal replaces what is saved, so a variable you removed is
    # forgotten. Other runs add the saved ones behind their own.
    env_is_interactive && return 0
    read_state "$ASIMOV_ENV_STATE" || true
}

# Write down this terminal's variables for the runs that can't see them. Only a
# scan does that: doctor and list change nothing.
save_env() {
    [[ "$ASIMOV_CONFIG_ENV_SOURCE" == saved && "$ASIMOV_COMMAND" == scan ]] || return 0
    [[ -z "$ASIMOV_DRY_RUN" && -z "$ASIMOV_NO_WRITE_CACHE" ]] || return 0
    env_is_interactive || return 0
    ensure_cache_dir
    cache_writable "$ASIMOV_ENV_STATE" || return 0
    current_env_records | write_state "$ASIMOV_ENV_STATE" || true
}

# Append to ASIMOV_FIXED_DIRS the folders that data/env-dirs.tsv names through
# environment variables. Sets ASIMOV_ENV_DIRS_COUNT, and ASIMOV_ENV_FAILED when
# the login shell could not be read.
load_env_dirs() {
    ASIMOV_ENV_DIRS_COUNT=0
    ASIMOV_ENV_FAILED=
    [[ "$ASIMOV_CONFIG_FIXED_DIRS_ENABLED" == "true" && "$ASIMOV_CONFIG_ENV_SOURCE" != off ]] || return 0

    local file="${ASIMOV_DATA}/env-dirs.tsv"
    require_data_file "$file"
    save_env

    local records
    if ! records="$(env_records)"; then
        ASIMOV_ENV_FAILED=1
        return 0
    fi

    # Looked up as text, not read from a here-string, which can hang (#138).
    local var sub value dir known nl=$'\n' key
    records="${nl}${records}${nl}"
    while IFS=$'\t' read -r var sub _ || [[ -n "$var" ]]; do
        [[ -z "$var" || "$var" == '#'* ]] && continue
        key="${nl}${var}="
        [[ "$records" == *"$key"* ]] || continue
        value="${records#*"$key"}"
        value="${value%%"$nl"*}"
        # GOPATH, CONDA_PKGS_DIRS and JULIA_DEPOT_PATH can list several folders; take the first.
        value="${value%%:*}"
        value="${value/#\~/$ASIMOV_ROOT}"
        [[ -n "$value" ]] || continue
        value="${value%/}"
        dir="$value"
        [[ "$sub" == '.' ]] || dir="${value}/${sub}"
        [[ -d "$dir" ]] && is_safe_env_dir "$dir" || continue
        for known in "${ASIMOV_FIXED_DIRS[@]}"; do
            [[ "$known" == "$dir" ]] && continue 2
        done
        ASIMOV_FIXED_DIRS+=("$dir")
        ASIMOV_ENV_DIRS_COUNT=$((ASIMOV_ENV_DIRS_COUNT + 1))
    done < "$file"
    return 0
}
