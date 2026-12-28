s/\[ "\$\(timeout 30 mokutil --sb-state\)" = "SecureBoot enabled" \]/timeout 30 mokutil --sb-state | grep -qx "SecureBoot enabled"/
