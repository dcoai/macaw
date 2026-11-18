defmodule Macaw.TabsTest do
  # The built-in tabs (spec/05 §5.6), through macaw_component's kit too.
  use ExUnit.Case, async: true

  alias Macaw.Builtin.Tabs
  alias Macaw.Component
  alias Macaw.Component.{Assigns, Context, Conformance}

  @now ~U[2026-11-18 12:00:00Z]
  @kit [
    now: @now,
    fixtures: [%{}, %{settings: %{"label" => "Views", "open" => "a"}, events: ["open"]}]
  ]

  use Macaw.Component.Conformance,
    component: Macaw.Builtin.Tabs,
    now: ~U[2026-11-18 12:00:00Z],
    fixtures: [%{}, %{settings: %{"label" => "Views", "open" => "a"}, events: ["open"]}]

  @panes [
    %{"name" => "a", "label" => "Alpha", "open" => true, "html" => {:safe, "<p>A</p>"}},
    %{"name" => "b", "label" => "B & co", "open" => false, "html" => nil}
  ]

  defp html(settings, opts \\ []) do
    {:ok, checked} = Component.settings(Tabs, Map.delete(settings, "panes"))
    {:ok, declarations} = Component.declarations(Tabs, checked)

    {:ok, context} =
      Context.new(
        [mode: Keyword.get(opts, :mode, :live), instance: "s-t", size: {600, 320}, now: @now] ++
          Keyword.take(opts, [:link])
      )

    settings = Map.merge(checked, Map.take(settings, ["panes"]))

    {:ok, assigns} =
      Assigns.new(
        context: context,
        settings: settings,
        declarations: declarations,
        drawn: :live,
        deliveries: %{},
        value: nil
      )

    assigns |> then(&Tabs.render(:container, &1)) |> Phoenix.HTML.safe_to_string()
  end

  @tag verifies: "tabs-declares"
  test "the tabs declare their parameters, event, default action, observations and panes" do
    assert {:ok, parameters} = Component.parameters(Tabs)
    assert %{type: :text, default: "Views"} = parameters["label"]
    assert %{type: :text, default: "", bindable: true} = parameters["open"]

    assert {:ok, d} = Component.declarations(Tabs, %{})
    assert d.events == ["open"]
    assert d.actions == [%{on: "open", set: "open", value: {:event, [:value, "open"]}}]
    assert d.observes == [:activate]
    assert d.reading == :glance
    assert d.slots == %{}
    assert {:ok, %{name: "macaw.tabs", kinds: [:container]}} = Component.info(Tabs)

    assert Tabs.panes() == {1, :infinity}
    assert Macaw.Container.counts(Tabs) == {1, :infinity}
    assert Tabs.shown(%{"open" => "b"}, ["a", "b"]) == ["b"]
    assert Tabs.shown(%{"open" => ""}, ["a", "b"]) == ["a"]
    assert Tabs.shown(%{"open" => "z"}, ["a", "b"]) == ["a"]
  end

  @tag verifies: "tabs-markup"
  test "the tabs render a named tab list with roving focus, each tab controlling its panel" do
    html = html(%{"label" => "Service", "panes" => @panes})

    assert html =~ ~s(<div role="tablist" class="mw-tabs-list" aria-label="Service">)

    assert html =~
             ~s(<button type="button" role="tab" class="mw-tabs-tab" id="s-t-tab-a" aria-controls="s-t-panel-a" aria-selected="true" tabindex="0" phx-click)

    assert html =~
             ~s(role="tab" class="mw-tabs-tab" id="s-t-tab-b" aria-controls="s-t-panel-b" aria-selected="false" tabindex="-1")

    assert html =~ "B &amp; co"
    assert html =~ ~s(&quot;open&quot;:&quot;b&quot;)

    assert html =~
             ~s(<div role="tabpanel" class="mw-tabs-panel" id="s-t-panel-a" aria-labelledby="s-t-tab-a" tabindex="0"><p>A</p></div>)

    assert html =~
             ~s(<div role="tabpanel" class="mw-tabs-panel" id="s-t-panel-b" aria-labelledby="s-t-tab-b" tabindex="0" hidden></div>)

    refute html =~ "style="

    linked =
      html(%{"panes" => @panes},
        mode: :socketless,
        link: fn %{value: v} -> "/?open=" <> v["open"] end
      )

    assert linked =~ ~s(<a href="/?open=b" role="tab" class="mw-tabs-tab" id="s-t-tab-b")
    refute linked =~ "phx-click"

    printed =
      html(
        %{"panes" => for(p <- @panes, do: %{p | "open" => true, "html" => {:safe, "<p>x</p>"}})},
        mode: :print
      )

    refute printed =~ "hidden"
    refute printed =~ "phx-click"
    assert length(Regex.scan(~r/<p>x<\/p>/, printed)) == 2

    alone = html(%{})
    assert alone =~ ~s(id="s-t-tab-pane")
    assert alone =~ ">Views</button>"

    assert Conformance.check(Tabs, @kit) == []
  end

  @tag verifies: "tabs-stylesheet"
  test "the stylesheet styles what the tabs emit, in the theme's colors only, at its address" do
    css = Tabs.stylesheet()
    assert Tabs.stylesheet_path() == Macaw.Component.Stylesheet.path(css)

    html = html(%{"panes" => @panes})

    for [_, classes] <- Regex.scan(~r/class="([^"]+)"/, html),
        class <- String.split(classes),
        do: assert(css =~ "." <> class, "no rule for #{class}")

    assert css =~ ~s(.mw-tabs-tab[aria-selected="true"])
    refute css =~ "url("
    refute css =~ "@import"

    for [_, value] <- Regex.scan(~r/color:([^;}]+)[;}]/, css),
        value not in ["inherit", "transparent"],
        do: assert(value =~ ~r/var\(--mw-[a-z-]+,#[0-9a-f]+\)/, value)
  end
end
