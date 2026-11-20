# Run after installing: zsh -lic 'source /path/to/repo/wsl/tests.zsh'
function _shell_parity_test() {
  emulate -L zsh
  local expected=${1:-$ZSH_CONFIG}
  [[ $ZSH_CONFIG == $expected ]] || { print -u2 'Wrong configuration path'; return 1; }
  [[ ${widgets[_hs-hist-up]} == user:* ]] || return 1
  [[ ${widgets[_hs-fzf-history]} == user:* ]] || return 1
  [[ ${widgets[_copy-selection]} == user:* ]] || return 1
  [[ $(bindkey '^R') == *'_hs-fzf-history' ]] || return 1
  [[ $(bindkey '^ ') == *'autosuggest-accept' ]] || return 1
  [[ $(bindkey '^[ ') == *'forward-word' ]] || return 1
  [[ ${ZSHZ[TAB_BINDING]} == *fzf-tab* ]] || return 1
  [[ ${_comps[z]} == _zshz && ${_comps[zshz]} == _zshz ]] || return 1
  local preview
  zstyle -s ':fzf-tab:complete:z:*' fzf-preview preview || return 1
  [[ $preview == *eza* && $preview == *'${realpath:-$word}'* ]] || return 1
  local tool
  for tool in zsh fzf eza bat pwsh.exe; do
    (( $+commands[$tool] )) || { print -u2 "Missing $tool"; return 1; }
  done
  fzf --zsh >/dev/null || return 1
  eza --all --group-directories-first --no-user --no-permissions \
    --classify --dereference --smart-group '--time-style=+%D - %I:%M%p' \
    --icons=always --color=always --color-scale=age --color-scale-mode=fixed \
    "$ZSH_CONFIG/wsl" >/dev/null || return 1
  local result
  result=$(function pbcopy() { cat >/dev/null }; ghash ABCDEF1234567890) || return 1
  [[ $result == abcdef12 ]] || return 1
  print 'PASS: shared ghost-history widgets, accept keys, fzf-tab/zsh-z bridge, eza preview styles and ghash.'
}
_shell_parity_test "$@" || { print -u2 'FAIL: WSL shell parity'; return 1; }
unfunction _shell_parity_test

function _process_helpers_test() {
  emulate -L zsh
  local name="-PsTest[$$] Sleep" result
  (exec -a "$name" sleep 30) &
  local child=$!
  {
    local attempt
    for attempt in {1..20}; do
      result=$(psls "${(L)name}") || return 1
      [[ $result == "$child"$'\t'"$name 30" ]] && break
      sleep 0.05
    done
    [[ $result == "$child"$'\t'"$name 30" ]] || return 1
    [[ -z $(psls "$name absent") ]] || return 1
    result=$(psls "ps -ww -eo pid=,args=") || return 1
    [[ $result != *$'\t'"ps -ww -eo pid=,args="* ]] || return 1
    pskill '  ' >/dev/null 2>&1
    [[ $? == 2 ]] || return 1
    pskill "$name absent" >/dev/null || return 1
    pskill "$name" >/dev/null || return 1
    wait "$child" 2>/dev/null
    [[ $? == 137 ]] || return 1
    child=
  } always {
    if [[ -n $child ]]; then
      builtin kill "$child" 2>/dev/null
      wait "$child" 2>/dev/null
    fi
  }
  print 'PASS: literal process lookup and termination of a disposable process.'
}
_process_helpers_test || { print -u2 'FAIL: WSL process helpers'; return 1; }
unfunction _process_helpers_test
