# Customer VCL: custom/varnish.vcl, mounted read-only into varnish, included by varnish/config/default.vcl
# before its own subroutines: a sub vcl_recv here runs first, its return (pass), (synth) or (hash) skips the rest.
# It can use std, dynamic and the purge acl. Check it: docker compose exec varnish varnishadm vcl.list
# Apply a change: docker compose restart varnish (a compile error stops varnish: docker compose logs varnish)
#
#sub vcl_recv {
#  if (req.url ~ "^/custom-api/") { return (pass); }
#}
