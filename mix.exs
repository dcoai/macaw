defmodule Macaw.MixProject do
  use Mix.Project

  @source_url "https://github.com/dcoai/macaw"
  @version "0.5.0"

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
      # The document kernel, fragments and themes (spec/00 §4).
      {:macaw_layers, "~> 0.5.0"},
      # The data model, sources, deliveries and finishing (spec/00 §4). Pinned by commit to
      # its main at macaw_data#459's merge: it holds no color (#447), so `:color` is macaw's
      # own type and a column of colors is `:term` (#479, #481), what the definition
      # readers need is public (#453), so they live here (`Macaw.Definition`, #480, #484),
      # and a measure's format resolves its unit once (#459, the cost PreparedTest holds),
      # until the release carrying them (0.20.1); Hex ~> then (#483). The override: macaw_component
      # is pinned to its main at #447's merge, and no other dependency asks for macaw_data.
      # CI fetches it with the job's token, which macaw_data's job token allowlist names
      # this project for.
      {:macaw_data,
       git: "git@gitlab.conet.yarina.org:dco-tek/macaw/macaw_data.git",
       ref: "8a4fb232344d80fb89bdc9258c42fdd37b9c56a2",
       override: true},
      # The component contract (spec/00 §4). git until macaw_component releases the
      # many-row event form (`Client.events/2`, `Client.row_event/2`, its spec/02 §8.3,
      # macaw_component#80) the built-in table renders its rows with (#382), and the context's
      # selection (`Context.selection`, `Context.selected?/2`, its spec/02 §2, macaw_component#87)
      # `:pure` cells are handed (#419), and `Context.validated/1` (its spec/02 §2,
      # macaw_component#86, #88) each cell's context is built with from judged parts (#409),
      # `prepare/2` and the `prepared` assign (its spec/02 §1.1, macaw_component#89, #90) the
      # stat's and the meter's format is built in (#411), and `Client.row_scalar/1` (its
      # spec/02 §8.3, macaw_component#91, #92) the table encodes a row's identity with once
      # (#410), and the `held` assign (its spec/02 §1.2, macaw_component#93, #94) the table
      # takes the rows its runtime holds through (#465); Hex ~> then.
      # Pinned by commit to its main at macaw_component#102's merge: its slot types are
      # macaw_data's, `:term` for colors (#100, for #481), and the render context carries a
      # surface's colors (`Context.colors`, #101, #102, for #482), over macaw_data's main at
      # #447's merge; CI fetches it with the job's token, which macaw_component's job token
      # allowlist must name this project for. No dependency of this project asks for
      # macaw_component, so it needs no override.
      {:macaw_component,
       git: "git@gitlab.conet.yarina.org:dco-tek/macaw/macaw_component.git",
       ref: "0156a21e18f5d3955a85435d706d00cc38b2880f"},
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
