defmodule Macaw.DrawerAccordionSplitTest do
  # The built-in drawer, accordion and split (spec/05 §5.7–§5.9), through macaw_component's
  # kit too, and each on a page as a container of surfaces.
  use ExUnit.Case, async: true

  alias Macaw.Builtin.{Accordion, Drawer, Split}
  alias Macaw.{Component, Container, Page, Registry, State, Surface}
  alias Macaw.Component.{Assigns, Conformance, Context}
  alias Macaw.Data.Event

  @now ~U[2026-11-18 12:00:00Z]
  @registry Registry.new!([Macaw.Builtin, Macaw.Test.TemplatePackage])

  defmodule DrawerKit do
    use ExUnit.Case, async: true

    use Macaw.Component.Conformance,
      component: Macaw.Builtin.Drawer,
      now: ~U[2026-11-18 12:00:00Z],
      fixtures: [%{}, %{settings: %{"as" => "dialog", "open" => "pane"}, events: ["open"]}]
  end

  defmodule AccordionKit do
    use ExUnit.Case, async: true

    use Macaw.Component.Conformance,
      component: Macaw.Builtin.Accordion,
      now: ~U[2026-11-18 12:00:00Z],
      fixtures: [%{}, %{settings: %{"open" => "pane"}, events: ["open"]}]
  end

  defmodule SplitKit do
    use ExUnit.Case, async: true

    use Macaw.Component.Conformance,
      component: Macaw.Builtin.Split,
      now: ~U[2026-11-18 12:00:00Z],
      fixtures: [
        %{},
        %{settings: %{"orientation" => "vertical", "open" => "first"}, events: ["open"]}
      ]
  end

  defp html(module, settings, opts \\ []) do
    {:ok, checked} = Component.settings(module, Map.delete(settings, "panes"))
    {:ok, declarations} = Component.declarations(module, checked)

    {:ok, context} =
      Context.new(
        [
          mode: Keyword.get(opts, :mode, :live),
          instance: "s-c",
          size: {600, 320},
          now: @now,
          heading_level: 3
        ] ++ Keyword.take(opts, [:link])
      )

    {:ok, assigns} =
      Assigns.new(
        context: context,
        settings: Map.merge(checked, Map.take(settings, ["panes"])),
        declarations: declarations,
        drawn: :live,
        deliveries: %{},
        value: nil
      )

    module.render(:container, assigns) |> Phoenix.HTML.safe_to_string()
  end

  defp pane(name, open?, html \\ nil),
    do: %{"name" => name, "label" => String.capitalize(name), "open" => open?, "html" => html}

  defp link(%{value: %{"open" => open}}), do: "/?open=" <> open

  defp kit(module, fixtures), do: Conformance.check(module, now: @now, fixtures: fixtures)

  # A page whose main holds one container over two (or one) surfaces.
  defp page_of(component, panes, settings \\ %{}) do
    pane_surfaces =
      Map.new(panes, fn %{surface: s} ->
        {s,
         Surface.build!(s, cells: [{"test.note", name: "n", settings: %{"text" => "in " <> s}}])}
      end)

    home =
      Surface.build!("home", cells: [{component, name: "c", panes: panes, settings: settings}])

    {:ok, page} =
      Page.new(
        name: "home",
        path: "/",
        title: "Home",
        h1: "Home",
        template: ["site"],
        regions: %{"main" => ["home"]}
      )

    Page.validate(page, @registry, surfaces: Map.put(pane_surfaces, "home", home), sources: %{})
  end

  defp open(state, value) do
    {:ok, event} =
      Event.new(
        name: "open",
        instance: "home-c",
        value: %{"open" => value},
        initiator: :visitor,
        time: @now
      )

    {:ok, state, ["c.open"]} = State.apply(state, event)
    state
  end

  defp render(v, states \\ %{}) do
    {:ok, html} =
      Container.render(v, "home", now: @now, ceiling: 10, sources: %{}, states: states)

    Phoenix.HTML.safe_to_string(html)
  end

  @tag verifies: "drawer-markup"
  test "the drawer's toggle expands and controls its panel, a disclosure or a dialog" do
    closed = html(Drawer, %{"label" => "Filters", "panes" => [pane("f", false)]})

    assert closed =~
             ~s(<button type="button" class="mw-drawer-toggle" id="s-c-toggle" aria-expanded="false" aria-controls="s-c-panel-f" phx-click)

    assert closed =~ ~s(&quot;open&quot;:&quot;f&quot;)
    assert closed =~ ">Filters</button>"

    assert closed =~
             ~s(<div class="mw-drawer-panel" role="region" id="s-c-panel-f" aria-labelledby="s-c-toggle" hidden></div>)

    open = html(Drawer, %{"open" => "f", "panes" => [pane("f", true, {:safe, "<p>F</p>"})]})
    assert open =~ ~s(aria-expanded="true")
    assert open =~ ~s(&quot;open&quot;:&quot;&quot;)
    assert open =~ ~s(aria-labelledby="s-c-toggle"><p>F</p></div>)

    dialog = html(Drawer, %{"as" => "dialog", "panes" => [pane("f", true, {:safe, "<p>F</p>"})]})

    assert dialog =~
             ~s(<dialog class="mw-drawer-panel" id="s-c-panel-f" aria-labelledby="s-c-toggle" open>)

    assert dialog =~ ~s(class="mw-drawer-close" aria-label="Close")
    assert dialog =~ "<p>F</p></dialog>"

    shut = html(Drawer, %{"as" => "dialog", "panes" => [pane("f", false)]})

    assert shut =~
             ~s(<dialog class="mw-drawer-panel" id="s-c-panel-f" aria-labelledby="s-c-toggle" hidden></dialog>)

    linked = html(Drawer, %{"panes" => [pane("f", false)]}, mode: :socketless, link: &link/1)
    assert linked =~ ~s(<a href="/?open=f" class="mw-drawer-toggle")
    refute linked =~ "phx-click"

    assert Drawer.panes() == {1, 1}
    assert Drawer.shown(%{"open" => "f"}, ["f"]) == ["f"]
    assert Drawer.shown(%{"open" => ""}, ["f"]) == []

    two = [%{name: "a", label: "A", surface: "sa"}, %{name: "b", label: "B", surface: "sb"}]

    assert {:error, [{[:regions, "main", 0, :cells, "c", :panes], {:pane_count, 1, 1}}]} =
             page_of("macaw.drawer", two)

    {:ok, v} = page_of("macaw.drawer", [%{name: "f", label: "Filters", surface: "sf"}])
    refute render(v) =~ "in sf"
    {:ok, state} = State.new(hd(Page.surfaces(v)).validated)
    assert render(v, %{"home" => open(state, "f")}) =~ "in sf"

    assert kit(Drawer, [%{}, %{settings: %{"as" => "dialog", "open" => "pane"}, events: ["open"]}]) ==
             []
  end

  @tag verifies: "accordion-markup"
  test "the accordion's headings each expand and control their panel, one open at a time" do
    html =
      html(Accordion, %{
        "label" => "Help",
        "panes" => [pane("a", true, {:safe, "<p>A</p>"}), pane("b", false)]
      })

    assert html =~ ~s(<div class="mw-accordion" role="group" aria-label="Help">)

    assert html =~
             ~s(<h3 class="mw-accordion-heading"><button type="button" class="mw-accordion-button" id="s-c-head-a" aria-expanded="true" aria-controls="s-c-panel-a")

    assert html =~ ~s(id="s-c-head-b" aria-expanded="false" aria-controls="s-c-panel-b")

    assert html =~
             ~s(<div role="region" class="mw-accordion-panel" id="s-c-panel-a" aria-labelledby="s-c-head-a"><p>A</p></div>)

    assert html =~ ~s(id="s-c-panel-b" aria-labelledby="s-c-head-b" hidden></div>)

    printed =
      html(
        Accordion,
        %{"panes" => [pane("a", true, {:safe, "x"}), pane("b", true, {:safe, "y"})]},
        mode: :print
      )

    refute printed =~ "hidden"
    refute printed =~ "phx-click"

    assert Accordion.shown(%{"open" => "b"}, ["a", "b"]) == ["b"]
    assert Accordion.shown(%{"open" => ""}, ["a", "b"]) == []

    panes = [%{name: "a", label: "A", surface: "sa"}, %{name: "b", label: "B", surface: "sb"}]
    {:ok, v} = page_of("macaw.accordion", panes)
    {:ok, state} = State.new(hd(Page.surfaces(v)).validated)
    closed = render(v)
    refute closed =~ "in sa"
    refute closed =~ "in sb"
    a = open(state, "a")
    assert render(v, %{"home" => a}) =~ "in sa"
    # Opening another closes the first.
    b = open(a, "b")
    shown = render(v, %{"home" => b})
    assert shown =~ "in sb"
    refute shown =~ "in sa"

    assert kit(Accordion, [%{}, %{settings: %{"open" => "pane"}, events: ["open"]}]) == []
  end

  @tag verifies: "split-markup"
  test "the split shows two regions with a separator, and its toggle collapses the second" do
    both = [pane("list", true, {:safe, "<p>L</p>"}), pane("detail", true, {:safe, "<p>D</p>"})]
    html = html(Split, %{"label" => "Mail", "position" => 34, "panes" => both})

    assert html =~
             ~s(<div class="mw-split mw-split-horizontal mw-split-30" role="group" aria-label="Mail">)

    assert html =~
             ~s(<div role="region" class="mw-split-pane" id="s-c-panel-list" aria-label="List"><p>L</p></div>)

    assert html =~
             ~s(<div role="separator" class="mw-split-separator" tabindex="0" aria-orientation="vertical" aria-valuenow="30" aria-valuemin="10" aria-valuemax="90" aria-controls="s-c-panel-list" aria-label="Resize List"></div>)

    assert html =~
             ~s(class="mw-split-toggle" id="s-c-toggle" aria-expanded="true" aria-controls="s-c-panel-detail")

    assert html =~ ~s(&quot;open&quot;:&quot;first&quot;)
    assert html =~ "Hide Detail"
    refute html =~ "style="

    collapsed =
      html(Split, %{
        "open" => "first",
        "orientation" => "vertical",
        "panes" => [hd(both), pane("detail", false)]
      })

    assert collapsed =~ "mw-split-vertical mw-split-50"
    assert collapsed =~ ~s(aria-orientation="horizontal")
    assert collapsed =~ ~s(aria-expanded="false")
    assert collapsed =~ ~s(id="s-c-panel-detail" aria-label="Detail" hidden></div>)
    assert collapsed =~ ~s(&quot;open&quot;:&quot;both&quot;)

    assert Split.step(34) == 30
    assert Split.step(5) == 10
    assert Split.step(96) == 90
    assert Split.shown(%{"open" => "first"}, ["a", "b"]) == ["a"]
    assert Split.shown(%{"open" => "both"}, ["a", "b"]) == ["a", "b"]

    css = Split.stylesheet()
    for n <- 10..90//10, do: assert(css =~ ".mw-split-#{n}{")

    one = [%{name: "a", label: "A", surface: "sa"}]

    assert {:error, [{[:regions, "main", 0, :cells, "c", :panes], {:pane_count, 2, 2}}]} =
             page_of("macaw.split", one)

    panes = [%{name: "a", label: "A", surface: "sa"}, %{name: "b", label: "B", surface: "sb"}]
    {:ok, v} = page_of("macaw.split", panes)
    assert render(v) =~ "in sb"
    {:ok, state} = State.new(hd(Page.surfaces(v)).validated)
    refute render(v, %{"home" => open(state, "first")}) =~ "in sb"

    assert kit(Split, [
             %{},
             %{settings: %{"orientation" => "vertical", "open" => "first"}, events: ["open"]}
           ]) == []
  end

  @tag verifies: ["drawer-markup", "accordion-markup", "split-markup"]
  test "the drawer's, accordion's and split's stylesheets style what they emit, in theme colors, at their address" do
    for {module, settings} <- [
          {Drawer, %{"panes" => [pane("f", true, {:safe, ""})], "as" => "dialog"}},
          {Accordion, %{"panes" => [pane("a", true), pane("b", false)]}},
          {Split, %{"panes" => [pane("a", true), pane("b", true)]}}
        ] do
      css = module.stylesheet()
      assert module.stylesheet_path() == Macaw.Component.Stylesheet.path(css)

      for [_, classes] <- Regex.scan(~r/class="([^"]+)"/, html(module, settings)),
          class <- String.split(classes),
          do: assert(css =~ "." <> class, "#{inspect(module)}: no rule for #{class}")

      refute css =~ "url("
      refute css =~ "@import"

      for [_, value] <- Regex.scan(~r/color:([^;}]+)[;}]/, css),
          value not in ["inherit", "transparent"],
          do: assert(value =~ ~r/var\(--mw-[a-z-]+,#[0-9a-f]+\)/, value)
    end
  end
end
