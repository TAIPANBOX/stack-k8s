# The hub's public host is a DNS name and nothing else. Sourced by hub/up.sh, which stores it in a ConfigMap,
# and by hub/add-site.sh, which writes it into a site's settings file, one NAME=value a line: a line break or
# a slash in it would be a setting or a URL nobody wrote.
hub_host_ok() { # HOST: two or more labels of letters, digits and inner hyphens, at most 243 characters
  local LC_ALL=C label='[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?'
  [ "${#1}" -le 243 ] && [[ "$1" =~ ^($label\.)+$label$ ]]   # 243 leaves room for "wardryx." within 253
}
