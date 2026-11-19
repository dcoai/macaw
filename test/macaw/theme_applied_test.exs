defmodule Macaw.ThemeAppliedTest do
  # Rendering applies the viewer's chosen theme (#450; spec/03 §1.7.3, spec/06 §3.6.1,
  # spec/12 §1.1): resolved among the registry's themes, in every cell's context, the
  # surface's class and the stylesheet the page links; unset, byte for byte as before.
  use ExUnit.Case, async: true

  alias Macaw.{Registry, State, Surface}
  alias Macaw.Component.Stylesheet
  alias Macaw.Data.Event
  alias Macaw.Layers.Theme
  alias Macaw.Layers.Theme.Sheet
  alias Macaw.State.Persistence.Url

  @now ~U[2026-11-19 12:00:00Z]
  @sources %{"services" => {%Macaw.Test.Rows{}, nil}}

  defp house, do: Theme.new!(name: :house_blend)

  defp registry,
    do: Registry.new!([Macaw.Builtin, Macaw.Test.StatePackage], themes: [house()])

  # A table whose sort event sets the theme from its value's `sort` key, a theme chooser,
  # and a second cell, so "every cell" means more than one.
  defp validated do
    surface =
      Surface.build!("status",
        title: "Status",
        cells: [
          {"macaw.table",
           name: "services",
           source: "services",
           actions: [%{on: "sort", set: "theme", value: {:event, [:value, "sort"]}}]},
          {"test.brush", name: "brush"}
        ]
      )

    {:ok, validated} = Surface.validate(surface, registry(), @sources)
    validated
  end

  defp state(validated, values \\ %{}) do
    {:ok, state} = State.new(validated, instances: %{viewer: "v-7"})
    {:ok, state, _changed, []} = State.put(state, values)
    state
  end

  defp env(state, extra \\ []),
    do: [now: @now, ceiling: 100, sources: @sources, state: state] ++ extra

  defp html(validated, env), do: validated |> Surface.render(env) |> Phoenix.HTML.safe_to_string()

  defp themes(validated, env) do
    {:ok, cells} = Surface.cells(validated, Surface.fetch(validated, env), env)
    for cell <- cells, do: cell.assigns.context.theme
  end

  defp sheet(theme) do
    {:ok, css} = Sheet.rule(theme)
    {Stylesheet.path(css), css}
  end

  @tag verifies: "theme-preference-applied"
  test "a theme set reaches every cell's context, the surface's class and the stylesheet the page links" do
    v = validated()

    for {name, theme, class} <- [
          {"dark", Theme.dark(), "mw-theme-dark"},
          {"color_safe", Theme.color_safe(), "mw-theme-color-safe"},
          {"house_blend", house(), "mw-theme-house-blend"}
        ] do
      env = env(state(v, %{"theme" => name}))

      assert themes(v, env) == [theme, theme]
      assert html(v, env) =~ ~s(<div class="mw-surface #{class}" id="status">)

      assert Surface.theme(v, env) ==
               {:ok, %{theme: theme, class: class, stylesheet: sheet(theme), faults: []}}

      # The viewer's choice wins over the host's theme:, which stands only for no choice.
      host = env(state(v, %{"theme" => name}), theme: Theme.print())
      assert themes(v, host) == [theme, theme]
      assert {:ok, %{theme: ^theme, class: ^class}} = Surface.theme(v, host)
    end

    # The atom spelling of a name is its string's.
    assert {:ok, %{name: "dark"}} = Registry.theme(registry(), :dark)
  end

  @tag verifies: "theme-preference-applied"
  test "live, a theme change renders every cell again in the new theme; with no socket, the URL's theme renders" do
    v = validated()
    before = state(v)

    {:ok, event} =
      Event.new(
        name: "sort",
        instance: "status-services",
        value: %{"sort" => "dark"},
        initiator: :visitor,
        time: @now
      )

    {:ok, chosen, ["theme"]} = State.apply(before, event)
    live = env(chosen, mode: :live)

    # Every cell renders again, and each re-rendered cell is in the new theme.
    %{render: names} = State.affected(chosen, ["theme"])
    assert names == ["services", "brush"]
    {:ok, cells} = Surface.cells(v, names, Surface.fetch(v, live), live)
    assert for(c <- cells, do: c.assigns.context.theme) == [Theme.dark(), Theme.dark()]
    {:ok, %{open: open}} = Surface.chrome(v, live)
    assert Phoenix.HTML.safe_to_string(open) =~ ~s(class="mw-surface mw-theme-dark")

    # With no socket: the choice persisted into the URL and restored on the next request.
    carrier = State.persist(chosen, Url, %{})
    assert carrier["status"]["theme"] == "dark"
    {:ok, restored, []} = State.restore(before, Url, carrier)
    socketless = env(restored, mode: :socketless)

    assert themes(v, socketless) == [Theme.dark(), Theme.dark()]
    assert html(v, socketless) =~ ~s(<div class="mw-surface mw-theme-dark" id="status">)
    assert {:ok, %{theme: theme, class: "mw-theme-dark"}} = Surface.theme(v, socketless)
    assert theme == Theme.dark()
  end

  @tag verifies: "render-theme-unset"
  test "unset, a render is byte for byte a render with no state, in the env's theme or the default" do
    v = validated()
    unset = env(state(v))
    stateless = Keyword.delete(unset, :state)

    # A chosen theme changes the render, so the comparisons below can tell.
    refute html(v, env(state(v, %{"theme" => "dark"}))) == html(v, unset)

    assert html(v, unset) == html(v, stateless)
    assert html(v, unset) =~ ~s(<div class="mw-surface" id="status">)
    refute html(v, unset) =~ "mw-theme"
    assert themes(v, unset) == [Theme.default(), Theme.default()]

    printed = env(state(v), theme: Theme.print())
    assert html(v, printed) == html(v, Keyword.delete(printed, :state))
    assert themes(v, printed) == [Theme.print(), Theme.print()]

    assert Surface.chrome(v, unset) == Surface.chrome(v, stateless)

    assert Surface.theme(v, unset) ==
             {:ok,
              %{
                theme: Theme.default(),
                class: nil,
                stylesheet: sheet(Theme.default()),
                faults: []
              }}

    assert {:ok, %{theme: theme, class: nil}} = Surface.theme(v, printed)
    assert theme == Theme.print()
  end

  @tag verifies: "render-theme-unknown"
  test "a theme the registry doesn't hold is a fault, and the render falls back as if unset" do
    v = validated()

    # A theme the registry holds is applied, so the fallback below is a fallback.
    assert html(v, env(state(v, %{"theme" => "dark"}))) =~ "mw-theme-dark"

    # A name, so the state takes it; no theme of that name, so the render can't.
    unknown = env(state(v, %{"theme" => "solarized"}))
    assert html(v, unknown) == html(v, env(state(v)))
    assert themes(v, unknown) == [Theme.default(), Theme.default()]

    assert Surface.theme(v, unknown) ==
             {:ok,
              %{
                theme: Theme.default(),
                class: nil,
                stylesheet: sheet(Theme.default()),
                faults: [{[:state, "theme"], {:unknown_theme, "solarized"}}]
              }}

    # The fallback is the env's theme when it gives one.
    hosted = env(state(v, %{"theme" => "solarized"}), theme: Theme.print())
    assert themes(v, hosted) == [Theme.print(), Theme.print()]
    assert {:ok, %{theme: theme, faults: [_]}} = Surface.theme(v, hosted)
    assert theme == Theme.print()

    # A registry without a host's theme doesn't hold it.
    {:ok, plain} =
      Surface.validate(
        v.surface,
        Registry.new!([Macaw.Builtin, Macaw.Test.StatePackage]),
        @sources
      )

    assert {:ok, %{faults: [{[:state, "theme"], {:unknown_theme, "house_blend"}}]}} =
             Surface.theme(plain, env(state(plain, %{"theme" => "house_blend"})))

    # theme/2's own faults, by key, never a raise.
    unset = env(state(v))
    assert Surface.theme(v, [{:theme, :nope} | unset]) == {:error, [{[:theme], :not_a_theme}]}

    assert Surface.theme(v, [{:state, nil} | unset]) == {:error, [{[:state], :duplicate}]}

    assert Surface.theme(v, Keyword.put(unset, :state, :nope)) ==
             {:error, [{[:state], {:type, :state}}]}

    assert Surface.theme(v, [:x]) == {:error, [{[], {:type, :keyword}}]}

    bad = %{Theme.default() | name: "Not words"}

    assert Surface.theme(v, Keyword.put(unset, :theme, bad)) ==
             {:error, [{[:theme, :name], {:type, :word}}]}
  end

  @tag verifies: "registry-themes"
  test "a registry holds the built-in themes and the host's, closed to any other" do
    builtin = Registry.from_config!([])
    names = ["color_safe", "dark", "default", "print"]

    {:ok, empty} = Registry.new([])
    assert empty |> Map.get(:themes, %{}) |> Map.has_key?("dark")
    assert for({name, _theme} <- Registry.themes(builtin), do: name) == names
    assert Registry.theme(builtin, "dark") == {:ok, Theme.dark()}
    assert Registry.theme(builtin, :print) == {:ok, Theme.print()}
    assert Registry.theme(builtin, "house_blend") == :error
    assert Registry.theme(builtin, nil) == :error

    {:ok, configured} = Registry.from_config(themes: [house()])
    assert Registry.theme(configured, :house_blend) == {:ok, house()}

    assert for({name, _} <- Registry.themes(configured), do: name) ==
             Enum.sort(["house_blend" | names])

    assert {:error, faults} =
             Registry.new([],
               themes: [house(), :nope, %{house() | name: "Bad name"}, Theme.dark()]
             )

    assert faults == [
             {[:themes], {:duplicate_theme, "dark"}},
             {[:themes, 1], {:type, :theme}},
             {[:themes, 2, :name], {:type, :word}}
           ]

    assert Registry.new([], themes: :nope) == {:error, [{[:themes], {:type, :list}}]}

    assert_raise ArgumentError, ~r/duplicate_theme/, fn ->
      Registry.from_config!(themes: [Theme.dark()])
    end
  end
end
