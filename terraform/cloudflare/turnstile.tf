# The public site runs outside the homelab. Keep its widget intact.
removed {
  from = cloudflare_turnstile_widget.fern

  lifecycle {
    destroy = false
  }
}
