# Used by "mix format"
[
  plugins: [Styler],
  # CI runs Elixir 1.16.2, so don't let Styler rewrite code into newer stdlib APIs
  styler: [minimum_supported_elixir_version: "1.15.0"],
  line_length: 99,
  inputs: [
    "{mix,.formatter}.exs",
    "{config,codegen,lib,test}/**/*.{ex,exs}",
    "priv/specs/**/*.exs"
  ]
]
