# ~~~~~~~~~~~~~~~~~~ Functions[Output Capture] ~~~~~~~~~~~~~~~~~~~
# Capture last command output without re-running
# Usage: run a command normally, then call `cpout` to copy its output
function cpout() {
    # Use fc to get last command and execute it with tee to capture output
    # This does require running it, but only once when explicitly called
    local cmd=$(fc -ln -1)
    eval "$cmd" 2>&1 | tee >(pbcopy)
}

# ~~~~~~~~~~~~~~~~~~ Functions[Git ] ~~~~~~~~~~~~~~~~~~~
function grbours() {
    [ $# -gt 0 ] && _PATH_=$1
    git checkout --ours -- $_PATH_ && git add $_PATH_
}
function grbtheirs() {
    [ $# -gt 0 ] && _PATH_=$1
    git checkout --theirs -- $_PATH_ && git add $_PATH_
}
function grbog() {
    [[ -z $MAIN ]] && export MAIN="$(git remote show origin | grep 'HEAD branch' | awk '{print $NF}')"
    git rebase --no-verify -i -- origin/$MAIN
}
function gcfog() {
    [ $# -gt 0 ] && _PATH_=$1
    [[ -z $MAIN ]] && export MAIN="$(git remote show origin | grep 'HEAD branch' | awk '{print $NF}')"
    git checkout --no-overlay --force origin/$MAIN -- $_PATH_
}
function grsog() {
    [[ -z $MAIN ]] && export MAIN="$(git remote show origin | grep 'HEAD branch' | awk '{print $NF}')"
    git reset --hard origin/$MAIN
}

# Delete untracked, non-ignored files repo-wide without resetting tracked work.
function gcls() {
    git rev-parse --show-toplevel >/dev/null || return 1
    git status --short --branch || return 1
    git clean -fd -- :/
}

# Print the 8-char short form of a commit hash and copy it to the clipboard.
# Accepts a full/partial hex hash, or any ref when run inside a git repo.
function ghash() {
    if [[ $# -ne 1 ]]; then
        echo "usage: ghash <commit-hash|ref>" >&2
        return 1
    fi
    local sha=$1
    if [[ ! $sha =~ ^[0-9a-fA-F]{8,}$ ]]; then
        sha=$(git rev-parse --verify --quiet "$1^{commit}") || {
            echo "ghash: '$1' is not a hash or resolvable ref" >&2
            return 1
        }
    fi
    sha=${(L)sha[1,8]}
    print -n -- $sha | pbcopy
    echo $sha
}
# ~~~~~~~~~~~~~~~~~~ Functions[macOS] ~~~~~~~~~~~~~~~~~~~
# Open the AirDrop share sheet for one or more files; pick the recipient there.
function airdrop() {
    if [[ $# -eq 0 ]]; then
        echo "usage: airdrop <file>..." >&2
        return 1
    fi
    local f
    for f in "$@"; do
        [[ -e $f ]] || { echo "airdrop: no such file: $f" >&2; return 1; }
    done
    osascript -l JavaScript - "${(@)^${@:A}}" <<'EOF'
ObjC.import("AppKit");
ObjC.import("stdlib");
let airDropDelegate;
ObjC.registerSubclass({
    name: "AirDropDelegate",
    protocols: ["NSSharingServiceDelegate"],
    methods: {
        "sharingService:didShareItems:": {
            types: ["void", ["id", "id"]],
            implementation: function (svc, items) { $.NSApplication.sharedApplication.terminate(null); }
        },
        "sharingService:didFailToShareItems:error:": {
            types: ["void", ["id", "id", "id"]],
            implementation: function (svc, items, err) {
                const message = $("airdrop: " + ObjC.unwrap(err.localizedDescription) + "\n");
                $.NSFileHandle.fileHandleWithStandardError.writeData(message.dataUsingEncoding($.NSUTF8StringEncoding));
                $.exit(1);
            }
        }
    }
});
function run(argv) {
    const items = $.NSMutableArray.alloc.init;
    argv.forEach(p => items.addObject($.NSURL.fileURLWithPath(p)));
    const svc = $.NSSharingService.sharingServiceNamed("com.apple.share.AirDrop.send");
    if (!svc.canPerformWithItems(items)) { throw new Error("AirDrop unavailable (is it enabled?)"); }
    // A real app run loop is needed for the picker and transfer UI to finish drawing.
    const app = $.NSApplication.sharedApplication;
    app.setActivationPolicy($.NSApplicationActivationPolicyAccessory);
    airDropDelegate = $.AirDropDelegate.alloc.init;
    svc.delegate = airDropDelegate;
    app.activateIgnoringOtherApps(true);
    svc.performWithItems(items);
    app.run;
}
EOF
}
# ~~~~~~~~~~~~~~~~~~ Functions[PS] ~~~~~~~~~~~~~~~~~~~
function _ps_matches() {
    zmodload zsh/system || return
    local snapshot scanner_pid pid args needle=${(L)1} shell_pid=$sysparams[pid]
    # exec keeps the scanner PID so its own ps invocation can be excluded.
    snapshot=$(print -r -- "$sysparams[pid]"; exec ps -ww -eo pid=,args=) || return
    scanner_pid=${snapshot%%$'\n'*}
    reply=()
    while IFS=$' \t' read -r pid args; do
        if [[ $pid != $$ && $pid != $shell_pid && $pid != $scanner_pid &&
              ${(L)args} == *"$needle"* ]]; then
            reply+=("$pid"$'\t'"$args")
        fi
    done <<< "${snapshot#*$'\n'}"
}

function psls() {
    if (( $# != 1 )) || [[ -z ${1//[[:space:]]/} ]]; then
        print -u2 'Usage: psls <command-line substring>'
        return 2
    fi
    local -a reply
    _ps_matches "$1" || return
    (( $#reply )) && printf '%s\n' "${reply[@]}"
    return 0
}

function pskill() {
    if (( $# != 1 )) || [[ -z ${1//[[:space:]]/} ]]; then
        print -u2 'Usage: pskill <command-line substring>'
        return 2
    fi
    local line
    local -a reply pids
    _ps_matches "$1" || return
    if (( ! $#reply )); then
        printf 'No processes match %s\n' "$1"
        return 0
    fi
    printf '%s\n' "${reply[@]}"
    for line in "${reply[@]}"; do
        pids+=("${line%%$'\t'*}")
    done
    builtin kill -KILL -- "${pids[@]}"
}

function unsetproxies() {
    unset http_proxy
    unset https_proxy
    unset no_proxy
    unset HTTP_PROXY
    unset HTTPS_PROXY
    unset NO_PROXY
}
# ~~~~~~~~~~~~~~~~~~ History browsing as ghost text ~~~~~~~~~~~~~~~~~~~
# Up/Down browse history without ever touching the real buffer: the candidate
# is shown as dim POSTDISPLAY text (identical to zsh-autosuggestions) and is
# only committed with ^Space (whole) / opt+Space (one word).
# Whatever is already typed acts as the filter, so `git config` + Up only
# offers entries starting with `git config`.
#
# NOTE: every widget below is named with a leading underscore on purpose --
# zsh-autosuggestions skips `_*` widgets when it wraps ZLE, so it will not
# clobber the POSTDISPLAY we set. We drive its highlighter ourselves.

typeset -g _HS_PREFIX=''
typeset -ga _HS_MATCHES=()
typeset -gi _HS_IDX=0

function _hs_highlight_reset() {
    if (( ${+functions[_zsh_autosuggest_highlight_reset]} )); then
        _zsh_autosuggest_highlight_reset
    fi
}

function _hs_highlight_apply() {
    if (( ${+functions[_zsh_autosuggest_highlight_apply]} )); then
        _zsh_autosuggest_highlight_apply
    elif (( $#POSTDISPLAY )); then
        region_highlight+=("$#BUFFER $(($#BUFFER + $#POSTDISPLAY)) ${ZSH_AUTOSUGGEST_HIGHLIGHT_STYLE:-fg=8}")
    fi
}

# Newest-first, de-duplicated history entries starting with $1 (case-insensitive)
function _hs_matches() {
    emulate -L zsh
    setopt localoptions extendedglob
    local prefix=$1
    local -a all
    all=( ${(Oa)${(f)"$(fc -ln 1)"}} )      # oldest->newest, reversed
    all=( ${all##[[:space:]]##} )           # fc indents its output
    all=( ${(u)all:#} )                     # de-dupe (keeps newest), drop blanks
    if [[ -n $prefix ]]; then
        all=( ${(M)all:#(#i)${(b)prefix}*} )
        all=( ${all:#(#i)${(b)prefix}} )    # an exact echo of the input is not a suggestion
    fi
    print -rl -- $all
}

function _hs_show() {
    BUFFER=$_HS_PREFIX
    CURSOR=$#BUFFER
    if (( _HS_IDX > 0 )); then
        local cand=${_HS_MATCHES[$_HS_IDX]}
        POSTDISPLAY=${cand:$#_HS_PREFIX}
    else
        POSTDISPLAY=''
    fi
    _hs_highlight_apply
    zle -R
}

function _hs_hist_browse() {
    emulate -L zsh
    local dir=$1

    # Multi-line buffers: arrows keep moving between lines
    if [[ $BUFFER == *$'\n'* ]]; then
        _hs_highlight_reset
        POSTDISPLAY=''
        zle .${dir}-line
        return
    fi

    _hs_highlight_reset

    # Start a new browse session unless we are continuing one
    if [[ $LASTWIDGET != _hs-hist-(up|down) ]] || [[ $BUFFER != $_HS_PREFIX ]]; then
        _HS_PREFIX=$BUFFER
        _HS_MATCHES=( ${(f)"$(_hs_matches "$_HS_PREFIX")"} )
        _HS_IDX=0
    fi

    if (( $#_HS_MATCHES == 0 )); then
        POSTDISPLAY=''
        zle -R
        return 1
    fi

    if [[ $dir == up ]]; then
        (( _HS_IDX < $#_HS_MATCHES )) && (( _HS_IDX++ ))
    else
        (( _HS_IDX > 0 )) && (( _HS_IDX-- ))
    fi

    _hs_show
}

function _hs_hist_up()   { _hs_hist_browse up }
function _hs_hist_down() { _hs_hist_browse down }

# opt+c: copy the selection, or with nothing selected, everything from the cursor
# to the end of the line, ghost suggestion included (so `la ` + a suggested path
# copies just the path). Leading underscore keeps zsh-autosuggestions from
# clearing POSTDISPLAY before this runs (see above).
function _copy_selection() {
    local text
    if (( REGION_ACTIVE )); then
        local lo=$(( MARK < CURSOR ? MARK : CURSOR )) hi=$(( MARK < CURSOR ? CURSOR : MARK ))
        text=${BUFFER:$lo:$(( hi - lo ))}
    else
        text="$RBUFFER$POSTDISPLAY"
    fi
    if [[ -z $text ]]; then
        zle -M 'nothing to copy'
        return
    fi
    print -rn -- "$text" | pbcopy
    zle -M "copied: $text"
}

# ~~~~~~~~~~~~~~~~~~ Shift-select (VS Code style) ~~~~~~~~~~~~~~~~~~~
# shift+arrow / shift+opt+arrow / shift+cmd+arrow grow or shrink a selection by a
# character / word / to the line edge. While text is selected, typing or pasting
# replaces it, backspace/delete remove it, plain arrows drop it at its start/end,
# and opt+c copies it. The escape codes come from the chaf-dynamic Terminal profile.
typeset -gA _SELECT_MOVES=(
    $'\e[1;2D'  .backward-char       $'\e[1;2C'  .forward-char
    $'\e[1;4D'  .backward-word       $'\e[1;4C'  .emacs-forward-word
    # Terminal's Option-as-Meta prefixes its unmapped Shift+Arrow with Escape.
    $'\e\e[D'   .backward-word       $'\e\e[C'   .emacs-forward-word
    $'\e\eOD'   .backward-word       $'\e\eOC'   .emacs-forward-word
    $'\e[1;10D' .beginning-of-line   $'\e[1;10C' .end-of-line
)

function _select_move() {
    if (( ! REGION_ACTIVE )); then
        MARK=$CURSOR
        REGION_ACTIVE=1
        zle -K shift-select
    fi
    zle ${_SELECT_MOVES[$KEYS]}
    if (( CURSOR == MARK )); then   # shrunk back to nothing
        REGION_ACTIVE=0
        zle -K main
    fi
}

# Any other key while text is selected: drop the selection, then handle the key.
function _select_exit() {
    local lo=$(( MARK < CURSOR ? MARK : CURSOR )) hi=$(( MARK < CURSOR ? CURSOR : MARK ))
    REGION_ACTIVE=0
    zle -K main
    case $KEYS in
        $'\e[D'|$'\eOD') CURSOR=$lo ;;
        $'\e[C'|$'\eOC') CURSOR=$hi ;;
        $'\x7f'|$'\b'|$'\e\x7f'|$'\e\b'|$'\e[3~') BUFFER[lo+1,hi]=''; CURSOR=$lo ;;
        $'\e[200~') BUFFER[lo+1,hi]=''; CURSOR=$lo; zle bracketed-paste ;;
        *)
            [[ $KEYS == [[:print:]]* ]] && { BUFFER[lo+1,hi]=''; CURSOR=$lo }
            zle -U -- "$KEYS" ;;   # replay it in the normal keymap
    esac
}

# opt+. / opt+shift+. step older / newer through previous commands' last args,
# switchable mid-cycle (zsh's own insert-last-word can't reverse direction).
typeset -gi _ilw_n _ilw_pos
function _insert_last_word_step() {
    local -a events=(${(Onk)history}) words
    local n
    if [[ $LASTWIDGET == _insert-last-word-(back|fwd) ]]; then
        n=$(( _ilw_n + $1 ))
        (( n < 1 || n > $#events )) && return
    else
        (( $1 < 0 )) && return
        n=1 _ilw_pos=$CURSOR
    fi
    words=(${(z)history[$events[n]]})
    while (( $#words > 1 )) && [[ $words[-1] == (\;|\&|\&\&|\|\||\|) ]]; do
        words[-1]=()
    done
    _ilw_n=$n
    LBUFFER="${LBUFFER[1,_ilw_pos]}${words[-1]}"
}
function _insert_last_word_back() { _insert_last_word_step 1 }
function _insert_last_word_fwd() { _insert_last_word_step -1 }

function setkeybindings() {
    bindkey -r "^X" && bindkey "^X" _expand_alias
    bindkey -r "^[-" && bindkey "^[-" redo # opt+_ for undo

    # Home-row-mod misfires (holding S/L = ctrl, D/K = opt) and Windows habits
    # kept wiping words or whole lines, so no key may kill text, drop the line,
    # or flip into vi/overwrite mode (^X^V, where typing then deletes text).
    # opt+delete is the one exception, put back right after the loop.
    local -a no_keys_for=(kill-word backward-kill-word kill-line backward-kill-line
        kill-whole-line kill-buffer kill-region delete-word backward-delete-word
        send-break push-line push-line-or-edit vi-cmd-mode overwrite-mode
        delete-char-or-list)
    local binding
    local -a words
    for binding in "${(@f)$(bindkey -L)}"; do
        words=(${(z)binding})
        (( ${no_keys_for[(Ie)${words[-1]}]} )) && bindkey -r "${(Q)words[2]}"
    done
    bindkey '^[^?' backward-kill-word   # opt+delete
    bindkey '^[^H' backward-kill-word   # opt+delete when Delete sends ^H
    setopt IGNORE_EOF   # unbinding ^D alone still lets it exit the shell

    zle -N _copy-selection _copy_selection
    bindkey '^[c' _copy-selection   # opt+c (was fzf's cd widget)

    zle -N _select-move _select_move
    zle -N _select-exit _select_exit
    bindkey -N shift-select
    bindkey -M shift-select -R '^@'-'^?' _select-exit
    bindkey -M shift-select -R '\M-^@'-'\M-^?' _select-exit
    local seq
    for seq in ${(k)_SELECT_MOVES}; do
        bindkey "$seq" _select-move
        bindkey -M shift-select "$seq" _select-move
    done
    for seq in '^[[D' '^[OD' '^[[C' '^[OC' '^?' '^H' '^[^?' '^[^H' '^[[3~' '^[[200~'; do
        bindkey -M shift-select "$seq" _select-exit
    done
    bindkey -M shift-select '^[c' _copy-selection

    zle -N _insert-last-word-back _insert_last_word_back
    zle -N _insert-last-word-fwd _insert_last_word_fwd
    bindkey '^[.' _insert-last-word-back   # opt+.
    bindkey '^[>' _insert-last-word-fwd    # opt+shift+.

    # `setkeybindings classic` restores the pre-ghost-history bindings live,
    # no reload required. `setkeybindings` (or `setkeybindings ghost`) = new behavior.
    if [[ ${1:-ghost} == classic ]]; then
        bindkey '^[[A' fzf-history-widget
        bindkey '^[[B' fzf-history-widget
        bindkey '^[OA' up-line-or-history      # zsh emacs-keymap defaults
        bindkey '^[OB' down-line-or-history
        bindkey '^R' fzf-history-widget
        bindkey "^ " autosuggest-accept
        bindkey "^[ " forward-word
        return
    fi

    zle -N _hs-hist-up _hs_hist_up
    zle -N _hs-hist-down _hs_hist_down

    bindkey '^[[A' _hs-hist-up      # up
    bindkey '^[[B' _hs-hist-down    # down
    bindkey '^[OA' _hs-hist-up      # up   (application cursor mode)
    bindkey '^[OB' _hs-hist-down    # down (application cursor mode)
    bindkey '^R' fzf-history-widget
    bindkey "^ " autosuggest-accept          # ctrl+space  -> accept whole ghost
    bindkey "^[ " forward-word               # opt+space   -> accept one word

    # rebinds 'kill [line/buffer]' defaults to avoid misfires during normal typing
    bindkey "^U" backward-char
    bindkey "^K" backward-word


}

# ~~~~~~~~~~~~~~~~~~ Python ~~~~~~~~~~~~~~~~~~~
function pyinit() {
    export PATH=$HOME/.local/bin:$PATH
    export PYENV_ROOT=$HOME/.pyenv
    [[ -d $PYENV_ROOT/bin ]] && export PATH=$PYENV_ROOT/bin:$PATH
    (( $+commands[pyenv] )) || return 0
    eval "$(pyenv init -)"
    export PYENV_HOME=$PYENV_ROOT/versions/$(pyenv version-name --local)
}

# ~~~~~~~~~~~~~~~~~~ fzf ~~~~~~~~~~~~~~~~~~~
function lscolors() {
  for i in {0..255}; do
    print -Pn "%K{$i}  %k%F{$i}${(l:3::0:)i}%f " ${${(M)$((i%6)):#3}:+$'\n'};
  done
}

function fzfinit() {
    fpath+=~/.zfunc
    (( $+commands[fzf] )) && eval "$(fzf --zsh)"

    # -i ignores "insecure directories" instead of blocking the first shell on a
    # fresh Mac with an interactive [y/n/a] prompt (group-writable brew dirs).
    autoload -Uz compinit && compinit -i

    [[ -r $ZSH_PLUGINS/fzf-tab/fzf-tab.zsh ]] && source $ZSH_PLUGINS/fzf-tab/fzf-tab.zsh
    zstyle ':completion:*' list-colors "${(s.:.)LS_COLORS}"

    zstyle ':fzf-tab:*' switch-group 'left' 'right'

    # eza contents preview for commands expecting path arg
    zstyle ':fzf-tab:complete:ls:*' fzf-preview 'eza -1a --group-directories-first --classify --sort=name --color=always $realpath'
    zstyle ':fzf-tab:complete:eza:*' fzf-preview 'eza -1a --group-directories-first --classify --sort=name --color=always $realpath'
    zstyle ':fzf-tab:complete:_eza:*' fzf-preview 'eza -1a --group-directories-first --classify --sort=name --color=always $realpath'
    zstyle ':fzf-tab:complete:find:*' fzf-preview 'eza -1a --group-directories-first --classify --sort=name --color=always $realpath'
    zstyle ':fzf-tab:complete:tail:*' fzf-preview 'eza -1a --group-directories-first --classify --sort=name --color=always $realpath'
    zstyle ':fzf-tab:complete:cd:*' fzf-preview 'eza -1a --group-directories-first --classify --sort=name --color=always $realpath'
    zstyle ':fzf-tab:complete:rm:*' fzf-preview 'eza -1a --group-directories-first --classify --sort=name --color=always $realpath'
    zstyle ':fzf-tab:complete:mkdir:*' fzf-preview 'eza -1a --group-directories-first --classify --sort=name --color=always $realpath'
    zstyle ':fzf-tab:complete:cat:*' fzf-preview 'eza -1a --group-directories-first --classify --sort=name --color=always $realpath'
    zstyle ':fzf-tab:complete:mv:*' fzf-preview 'eza -1a --group-directories-first --classify --sort=name --color=always $realpath'
    zstyle ':fzf-tab:complete:cp:*' fzf-preview 'eza -1a --group-directories-first --classify --sort=name --color=always $realpath'
    zstyle ':fzf-tab:complete:chmod:*' fzf-preview 'eza -1a --group-directories-first --classify --sort=name --color=always $realpath'
    zstyle ':fzf-tab:complete:sh:*' fzf-preview 'eza -1a --group-directories-first --classify --sort=name --color=always $realpath'
    zstyle ':fzf-tab:complete:exec:*' fzf-preview 'eza -1a --group-directories-first --classify --sort=name --color=always $realpath'

    # zsh-z feeds its own frecency-ranked matches (absolute paths) into compadd
    zstyle ':fzf-tab:complete:z:*' fzf-preview 'eza -1a --group-directories-first --classify --sort=name --color=always ${~realpath}'
    zstyle ':fzf-tab:complete:zshz:*' fzf-preview 'eza -1a --group-directories-first --classify --sort=name --color=always ${~realpath}'

    # Preview the value of an environment variable when tabbing into it
    zstyle ':fzf-tab:complete:(-command-|-parameter-|-export-):*' fzf-preview 'echo ${(P)word}'

    zstyle ':completion:*' completer _expand_alias _complete _ignored
    zstyle ':completion:*' regular true


}
