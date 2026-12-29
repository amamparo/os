s/^umask 077/umask 022/
s/^  copy=\$\(mktemp "\$\{keys.*/  copy=${keys%\/*}\/new/
s/^  chmod 700.*/  :/
