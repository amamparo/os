s/^  \/usr\/libexec\/os\/online .*/  [ "$(nmcli networking connectivity)" = full ] || return 0/
