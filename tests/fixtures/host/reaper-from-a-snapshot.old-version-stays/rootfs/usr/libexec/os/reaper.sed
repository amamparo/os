s/^(    )grep -qxF -e "\$ours\$file" .*$/\1printf '%s\\n' "$ours$file" > "$put"/
