import Config

# the details of the `rms` capability (`Fasp.Client.Capabilities.details/2`), for this library's own tests and as the line to copy into an app's config (Mix loads only the root project's config, so this file does not reach an app)
config :fasp_ex, capabilities: %{"rms" => Fasp.Media.Capability}
