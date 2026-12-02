defmodule Macaw.MixProject do
  use Mix.Project

  @source_url "https://github.com/dcoai/macaw"
  @version "0.6.0"

  # The tutorial, in reading order: its overview, then one chapter per file.
  @tutorial [
    "guides/tutorial.md",
    "guides/tutorial/01-first-surface.md",
    "guides/tutorial/02-sources.md",
    "guides/tutorial/03-schemas-and-data.md",
    "guides/tutorial/04-surfaces.md",
    "guides/tutorial/05-the-table.md",
    "guides/tutorial/06-components.md",
    "guides/tutorial/07-testing.md",
    "guides/tutorial/08-documents.md",
    "guides/tutorial/09-themes.md",
    "guides/tutorial/10-phoenix.md",
    "guides/tutorial/11-operations-and-derived.md"
  ]

  def project do
    [
      app: :macaw,
      version: @version,
      elixir: "~> 1.18",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      # A Hex package is built only from the clean, pushed release tag (dco-tek/macaw/macaw#190),
      # with the family's CI scripts unchanged (#268).
      aliases: [
        "hex.publish": [
          "cmd elixir #{Path.expand("~/Projects/claude-tools/macaw_ci_drift.exs")} .",
          "cmd elixir ci/release_guard.exs #{@version}",
          "hex.publish"
        ]
      ],
      description:
        "Macaw's core: composing pages out of independent components that share typed data and interactive state.",
      source_url: @source_url,
      package: package(),
      docs: [
        main: "readme",
        extras: ["README.md" | @tutorial] ++ ["CHANGELOG.md"],
        groups_for_extras: [Tutorial: @tutorial],
        # The changelog is history: it names functions a release removed, which render
        # unlinked. Every other page is held to no warning (the docs job, #317).
        skip_undefined_reference_warnings_on: ["CHANGELOG.md"],
        source_ref: "v#{@version}",
        logo: "brand/logo/macaw_scarlet.svg",
        assets: %{"brand/logo" => "brand/logo"}
      ]
    ]
  end

  def application, do: [extra_applications: [:logger]]

  # `test/support` holds the test components and sources surfaces are checked with.
  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  # Published on Hex from its public home, mirrored from GitLab (dco-tek/macaw/macaw#155).
  defp package do
    [
      licenses: ["MIT"],
      links: %{"GitHub" => @source_url, "Changelog" => "https://hexdocs.pm/macaw/changelog.html"},
      files: ~w(lib spec mix.exs README.md LICENSE CHANGELOG.md .formatter.exs)
    ]
  end

  defp deps do
    [
      # The package split (dco-tek/macaw/macaw#478 steps 3 to 5, #485, #487): what every Macaw
      # package shares is macaw_base's, and macaw_layers, macaw_data, macaw_units,
      # macaw_format and macaw_component take it from there. All six from Hex, since the
      # family's release (#478 step 9).
      # Names, faults and their formatter, the canonical encoding and digest, the version
      # line and the optional-callback check (spec/00 §4).
      {:macaw_base, "~> 0.1.1"},
      # The document kernel, fragments and themes (spec/00 §4), on macaw_base: it words its
      # own fault reasons (`Macaw.Layers.Words`, macaw_layers#69).
      {:macaw_layers, "~> 0.6.0"},
      # The data model, sources, deliveries and finishing (spec/00 §4), on macaw_base and
      # macaw_units, without macaw_layers or macaw_format (macaw_data#467, #469). It holds no
      # color (#447), so `:color` is macaw's own type and a column of colors is `:term` (#479,
      # #481); what the definition readers need is public (#453), so they live here
      # (`Macaw.Definition`, #480, #484).
      {:macaw_data, "~> 0.21.1"},
      # Units as meaning (spec/00 §4): UCUM codes, the currency extension and the fixed list
      # of quantities a schema's `quantity` is one of (`Macaw.Units.Quantity.all/0`) and the
      # text component's unit symbols (`Macaw.Units.Unit.symbol/2`)
      # (dco-tek/macaw/macaw#478 step 4, #487).
      {:macaw_units, "~> 0.1.0"},
      # Presentation (spec/00 §4): the stat's and meter's readings are written by a measure's
      # format (`Macaw.Format.for_measure/2`, #323), and the `units` preference is one of its
      # unit systems (`Macaw.Format.Quantity.systems/0`)
      # (dco-tek/macaw/macaw#478 step 5, #487). A measure's format resolves its unit once
      # (macaw_data#459, the cost PreparedTest holds).
      {:macaw_format, "~> 0.1.0"},
      # The component contract (spec/00 §4): the many-row event form (`Client.events/2`,
      # `Client.row_event/2`) the built-in table renders its rows with (#382), the context's
      # selection `:pure` cells are handed (#419), `Context.validated/1` (#409), `prepare/2`
      # and the `prepared` assign (#411), `Client.row_scalar/1` (#410), the `held` assign
      # (#465), its slot types macaw_data's, `:term` for colors (#481), and the render
      # context's colors (`Context.colors`, #482).
      {:macaw_component, "~> 0.13.0"},
      {:phoenix_html, "~> 4.1"},
      # The component kit reads renders with it; the built-in table is checked by the kit.
      {:lazy_html, "~> 0.1", only: :test},
      {:stream_data, "~> 1.1", only: :test},
      # The tutorial's chapter 10 runs on Phoenix and LiveView (ci/tutorial.exs, #275).
      {:phoenix_live_view, "~> 1.2", only: :test},
      # Docs for Hex (macaw_compose#155); dev only.
      {:ex_doc, "~> 0.34", only: :dev, runtime: false},
      # Spec, tests and code kept aligned (spec/00 §4.1); dev/test only.
      {:surfex, "~> 0.13.0", only: [:dev, :test], runtime: false}
    ]
  end
end
