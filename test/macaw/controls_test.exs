defmodule Macaw.ControlsTest do
  # The declared view controls (spec/05 §6.7, #452): a sort, a filter and a theme switch,
  # each writing its state through `set` actions, offered the state's current legal values,
  # working live through `apply/3` with `legal:` and with no socket through a GET form over
  # URL persistence (spec/03 §3.3), and passing macaw_component's kit.
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Macaw.{Registry, State, Surface}
  alias Macaw.Builtin.{Filter, Sort, ThemeSwitch}
  alias Macaw.Component
  alias Macaw.Component.Conformance
  alias Macaw.Layers.Theme
  alias Macaw.State.Persistence.Url

  doctest Macaw.Control

  @now ~U[2026-11-19 12:00:00Z]

  defp sources(rows \\ nil), do: %{"birds" => {%Macaw.Test.Birds{rows: rows}, nil}}

  defp registry, do: Registry.new!([Macaw.Builtin], themes: [Theme.new!(name: :house_blend)])

  # Collpa's demo as a document: the sort, the filter and the theme switch are cells, each
  # writing its state through actions, and the table reads the filter through its request.
  defp surface(extra \\ []) do
    Surface.build!(
      "demo",
      [
        state: %{
          "range" => %{type: :category, values_from: "birds.range"},
          "birds.sort" => %{type: :text, values: ["name", "range", "wingspan"], initial: "name"},
          "birds.order" => %{type: :category, values: ["asc", "desc"], initial: "asc"}
        },
        cells: [
          {"macaw.sort",
           name: "sort",
           kind: :control,
           actions: [
             %{on: "sort", set: "birds.sort", value: {:event, [:value, "sort"]}},
             %{on: "sort", set: "birds.order", value: {:event, [:value, "order"]}}
           ]},
          {"macaw.filter",
           name: "range",
           kind: :control,
           settings: %{"label" => "Range"},
           actions: [%{on: "filter", set: "range", value: {:event, :value}}]},
          {"macaw.theme_switch",
           name: "theme",
           kind: :control,
           actions: [%{on: "theme", set: "theme", value: {:event, :value}}]},
          {"macaw.table", name: "birds", source: "birds", params: %{"range" => {:state, "range"}}}
        ]
      ] ++ extra
    )
  end

  defp validated(rows \\ nil) do
    assert {:ok, validated} = Surface.validate(surface(), registry(), sources(rows))
    validated
  end

  defp env(extra), do: [sources: sources(), now: @now, ceiling: 100] ++ extra

  defp legal(validated, rows \\ nil) do
    assert {:ok, legal} = Surface.legal(validated, sources: sources(rows), now: @now)
    legal
  end

  defp html(validated, extra) do
    validated |> Surface.render(env(extra)) |> Phoenix.HTML.safe_to_string()
  end

  defp doc(html), do: LazyHTML.from_fragment(html)

  defp names(html) do
    html
    |> doc()
    |> LazyHTML.query("#demo-birds tbody tr td:first-child")
    |> Enum.map(&LazyHTML.text/1)
  end

  # Each option of a cell's selects, `{select's name, option's value, its words}`.
  defp options(html, cell) do
    for select <- html |> doc() |> LazyHTML.query("#demo-#{cell} select"),
        name = select |> LazyHTML.attribute("name") |> hd(),
        option <- LazyHTML.query(select, "option"),
        do: {name, option |> LazyHTML.attribute("value") |> hd(), LazyHTML.text(option)}
  end

  # The option a visitor picks, its value as the select sends it.
  defp pick(html, cell, words, at) do
    html
    |> options(cell)
    |> Enum.filter(fn {_name, _value, w} -> w == words end)
    |> Enum.at(at)
  end

  # A live option's value is the event's payload: sent as LiveView sends a form's change,
  # read by event/3 and applied with the legal values, as a live runtime does.
  defp choose(validated, state, html, cell, words, legal, at \\ 0) do
    {"mw", payload, _words} = pick(html, cell, words, at)
    params = %{"mw" => payload, "_target" => ["mw"]}
    {:ok, event} = State.event(validated, params, @now)
    State.apply(state, event, legal: legal)
  end

  # What a browser sends submitting a GET form: its hidden inputs and each select's chosen
  # option, the query a host's router decodes into params.
  defp submit(html, cell, chosen) do
    form = html |> doc() |> LazyHTML.query("#demo-#{cell} form")
    assert [action] = LazyHTML.attribute(form, "action")
    assert LazyHTML.attribute(form, "method") == ["get"]

    hidden =
      for input <- LazyHTML.query(form, ~s(input[type="hidden"])),
          do: {hd(LazyHTML.attribute(input, "name")), hd(LazyHTML.attribute(input, "value"))}

    selects =
      for select <- LazyHTML.query(form, "select") do
        name = hd(LazyHTML.attribute(select, "name"))

        value =
          case Map.fetch(chosen, name) do
            {:ok, value} ->
              value

            :error ->
              case LazyHTML.attribute(LazyHTML.query(select, "option[selected]"), "value") do
                [value] -> value
                [] -> select |> LazyHTML.query("option") |> LazyHTML.attribute("value") |> hd()
              end
          end

        {name, value}
      end

    {action, Plug.Conn.Query.decode(URI.encode_query(hidden ++ selects))}
  end

  defp to(params), do: "/demo?" <> Plug.Conn.Query.encode(params)

  @tag verifies: "controls-declares"
  test "the controls are declared built-ins of kind control, and their choices are judged at validation" do
    for {module, name, event} <- [
          {Sort, "macaw.sort", "sort"},
          {Filter, "macaw.filter", "filter"},
          {ThemeSwitch, "macaw.theme_switch", "theme"}
        ] do
      assert {:ok, %{name: ^name, kinds: [:control]}} = Component.info(module)
      assert module in Macaw.Builtin.__members__()
      assert module.chooses() == event
      assert Macaw.Control.control?(module)
      {:ok, declarations} = Component.declarations(module, %{})
      assert declarations.events == [event]
      assert declarations.actions == []
    end

    refute Macaw.Control.control?(Macaw.Builtin.Table)

    bad =
      Surface.build!("demo",
        state: %{
          "free" => %{type: :text},
          "many" => %{type: :category, values: ["a", "b"], multi: true},
          "one" => %{type: :category, values: ["a", "b"]}
        },
        cells: [
          {"macaw.filter", name: "none", kind: :control},
          {"macaw.filter",
           name: "free",
           kind: :control,
           actions: [%{on: "filter", set: "free", value: {:event, :value}}]},
          {"macaw.filter",
           name: "many",
           kind: :control,
           actions: [%{on: "filter", set: "many", value: {:event, :value}}]},
          {"macaw.filter",
           name: "path",
           kind: :control,
           actions: [%{on: "filter", set: "one", value: {:event, :identity}}]},
          {"macaw.sort",
           name: "twice",
           kind: :control,
           actions: [
             %{on: "sort", set: "one", value: {:event, [:value, "sort"]}},
             %{on: "sort", set: "one", value: {:event, [:value, "sort"]}}
           ]},
          {"macaw.sort",
           name: "mixed",
           kind: :control,
           actions: [
             %{on: "sort", set: "one", value: {:event, :value}},
             %{on: "sort", set: "one", value: {:event, [:value, "order"]}}
           ]},
          {"macaw.filter",
           name: "unknown",
           kind: :control,
           actions: [%{on: "filter", set: "nope", value: {:event, :value}}]}
        ]
      )

    assert Surface.validate(bad, registry(), %{}) ==
             {:error,
              [
                {[:cells, "free", :actions, 0, :set], {:no_choices, "free"}},
                {[:cells, "many", :actions, 0, :set], {:multi_state, "many"}},
                {[:cells, "mixed", :actions, 0, :value], {:type, :choice}},
                {[:cells, "mixed", :actions, 1, :value], {:type, :choice}},
                {[:cells, "none", :actions], {:no_choices, "filter"}},
                {[:cells, "path", :actions, 0, :value], {:type, :choice}},
                {[:cells, "twice", :actions, 0, :value], {:type, :choice}},
                {[:cells, "twice", :actions, 1, :value], {:type, :choice}},
                {[:cells, "unknown", :actions, 0, :set], {:unknown_state, "nope"}}
              ]}

    # The document holds the controls as written, through its map and JSON forms.
    {:ok, json} = Surface.to_json(surface())
    assert {:ok, surface()} == Surface.from_json(json)
    v = validated()
    assert v.offered == ["range"]

    assert v.cells["sort"].choices == [
             %{key: "sort", state: "birds.sort"},
             %{key: "order", state: "birds.order"}
           ]

    assert v.cells["theme"].choices == [%{key: nil, state: "theme"}]
    assert v.cells["birds"].choices == nil
  end

  @tag verifies: "controls-live"
  test "the table sorts and filters from the document's controls through apply/3 with legal:" do
    v = validated()
    legal = legal(v)
    {:ok, state} = State.new(v)
    live = html(v, mode: :live, state: state, legal: legal)
    assert names(live) == ["Hyacinth", "Lear's", "Military", "Scarlet", "Spix's"]

    # Each select is in a form of its own that sends the one event every control sends.
    assert live
           |> doc()
           |> LazyHTML.query(~s(#demo-range form[phx-change="mw-event"]))
           |> Enum.count() == 1

    assert live
           |> doc()
           |> LazyHTML.query(~s(#demo-sort form[phx-change="mw-event"]))
           |> Enum.count() == 2

    {:ok, state, ["range"]} = choose(v, state, live, "range", "east", legal)
    filtered = html(v, mode: :live, state: state, legal: legal)
    assert names(filtered) == ["Lear's", "Spix's"]

    # The sort's field select carries the current order, and its order select the field.
    {:ok, state, ["birds.sort"]} = choose(v, state, filtered, "sort", "wingspan", legal)
    sorted = html(v, mode: :live, state: state, legal: legal)
    {:ok, state, ["birds.order"]} = choose(v, state, sorted, "sort", "Descending", legal)
    assert names(html(v, mode: :live, state: state, legal: legal)) == ["Lear's", "Spix's"]

    assert State.values(state) |> Map.take(["birds.sort", "birds.order", "range"]) ==
             %{"birds.sort" => "wingspan", "birds.order" => "desc", "range" => "east"}

    # "All" clears the filter, and every row returns in the chosen order.
    shown = html(v, mode: :live, state: state, legal: legal)
    {:ok, state, ["range"]} = choose(v, state, shown, "range", "All", legal)

    assert names(html(v, mode: :live, state: state, legal: legal)) ==
             ["Hyacinth", "Lear's", "Scarlet", "Military", "Spix's"]

    # A value the data doesn't hold, sent by hand, is refused and the state kept; a write
    # the host gives no legal values for is unchecked, never applied.
    forged = ~s({"instance":"demo-range","name":"filter","value":"west"})
    {:ok, event} = State.event(v, %{"mw" => forged}, @now)

    assert State.apply(state, event, legal: legal) ==
             {:error, [{[:state, "range"], {:not_allowed, "west"}}]}

    {:ok, east} = State.event(v, %{"mw" => String.replace(forged, "west", "east")}, @now)

    assert State.apply(state, east, legal: %{}) ==
             {:error, [{[:state, "range"], {:unchecked, :values_from}}]}

    # The theme switch sets the theme preference, which the render applies by itself.
    {:ok, state, ["theme"]} = choose(v, state, shown, "theme", "house blend", legal)

    assert html(v, mode: :live, state: state, legal: legal) =~
             ~s(class="mw-surface mw-theme-house-blend")
  end

  @tag verifies: "controls-rerender"
  test "a control renders again when its state changes, and its live forms carry stable ids" do
    v = validated()
    legal = legal(v)
    {:ok, state} = State.new(v)

    # Each control is a reader of the states it chooses, beside what read them already: the
    # table's request reads range, so it is fetched and rendered too.
    assert State.affected(state, ["range"]) ==
             %{fetch: [{"birds", "rows"}], render: ["range", "birds"]}

    assert "sort" in State.affected(state, ["birds.sort"]).render
    assert "sort" in State.affected(state, ["birds.order"]).render
    assert "theme" in State.affected(state, ["theme"]).render

    # Whatever wrote it, an event or an owner's put, the control renders at its new current.
    {:ok, put, ["range"], []} = State.put(state, %{"range" => "east"})
    assert "range" in State.affected(put, ["range"]).render

    selected = fn html, cell ->
      for o <- html |> doc() |> LazyHTML.query("#demo-#{cell} option[selected]"),
          do: LazyHTML.text(o)
    end

    assert selected.(html(v, mode: :live, state: put, legal: legal), "range") == ["east"]
    live = html(v, mode: :live, state: state, legal: legal)
    {:ok, chose, ["birds.sort"]} = choose(v, state, live, "sort", "wingspan", legal)
    assert "sort" in State.affected(chose, ["birds.sort"]).render
    assert "wingspan" in selected.(html(v, mode: :live, state: chose, legal: legal), "sort")

    # A surface with no control has the readers it had: only what binds a state reads it.
    plain =
      Surface.build!("plain",
        state: %{"range" => %{type: :category, values_from: "birds.range"}},
        cells: [
          {"macaw.table", name: "birds", source: "birds", params: %{"range" => {:state, "range"}}}
        ]
      )

    {:ok, pv} = Surface.validate(plain, registry(), sources())
    {:ok, pstate} = State.new(pv)
    assert State.affected(pstate, ["range"]) == %{fetch: [{"birds", "rows"}], render: ["birds"]}

    # Each live form has an id of its own, its choice's place, and no id repeats.
    forms = live |> doc() |> LazyHTML.query(~s(form[phx-change="mw-event"]))
    ids = for form <- forms, do: form |> LazyHTML.attribute("id") |> hd()

    assert ids == [
             "demo-sort-choice-0-form",
             "demo-sort-choice-1-form",
             "demo-range-choice-0-form",
             "demo-theme-choice-0-form"
           ]

    all =
      for node <- live |> doc() |> LazyHTML.query("[id]"),
          do: node |> LazyHTML.attribute("id") |> hd()

    assert all == Enum.uniq(all)
  end

  @tag verifies: "controls-socketless"
  test "with no socket each control is a GET form over the URL that restore/4 reads back" do
    v = validated()
    legal = legal(v)
    visit = %{"page" => "2"}
    {:ok, fresh} = State.new(v)
    links = [params: visit, to: &to/1]
    first = html(v, state: fresh, links: links)

    # A GET form a control: the page's path, the visit's params kept as hidden inputs, each
    # select named by its state's URL parameter and each option the text persistence writes.
    assert options(first, "range") == [
             {"demo[range]", "", "All"},
             {"demo[range]", "central", "central"},
             {"demo[range]", "east", "east"},
             {"demo[range]", "south", "south"}
           ]

    assert Enum.map(options(first, "sort"), &elem(&1, 0)) |> Enum.uniq() ==
             ["demo[birds.sort]", "demo[birds.order]"]

    refute first =~ "phx-change"
    assert first =~ ~s(<button type="submit" class="mw-control-apply">Apply</button>)

    {"/demo", params} = submit(first, "range", %{"demo[range]" => "east"})
    assert params == %{"page" => "2", "demo" => %{"range" => "east"}}
    {:ok, state, []} = State.restore(fresh, Url, params, legal: legal)
    filtered = html(v, state: state, links: [params: params, to: &to/1])
    assert names(filtered) == ["Lear's", "Spix's"]

    # The next form keeps the filter chosen, and its own selects write the sort.
    {"/demo", params} =
      submit(filtered, "sort", %{"demo[birds.sort]" => "wingspan", "demo[birds.order]" => "desc"})

    assert params["demo"]["range"] == "east"
    assert params["page"] == "2"
    {:ok, state, []} = State.restore(fresh, Url, params, legal: legal)
    assert names(html(v, state: state)) == ["Lear's", "Spix's"]
    assert State.get(state, "birds.order") == {:ok, "desc"}

    {"/demo", params} =
      submit(html(v, state: state, links: [params: params, to: &to/1]), "theme", %{
        "demo[theme]" => "dark"
      })

    {:ok, themed, []} = State.restore(fresh, Url, params, legal: legal)
    assert html(v, state: themed) =~ ~s(class="mw-surface mw-theme-dark")

    # With no links a socketless render's controls are the live forms, inert until the
    # socket connects; in neutral and print, the choices as text with no form and no wire.
    assert html(v, state: fresh) =~ ~s(phx-change="mw-event")

    for mode <- [:neutral, :print] do
      quiet = html(v, mode: mode, state: state, links: links)
      refute quiet =~ "<form"
      refute quiet =~ "phx-"

      assert quiet =~
               ~s(<span class="mw-control-label">Range</span> <span class="mw-control-chosen">east</span>)

      assert quiet =~ ~s(<span class="mw-control-chosen">Descending</span>)
    end
  end

  @tag verifies: "controls-refused"
  test "an illegal value from a hand-made GET is refused and falls back as restore/3 does" do
    v = validated()
    legal = legal(v)
    {:ok, fresh} = State.new(v)
    {:ok, east, []} = State.restore(fresh, Url, %{"demo" => %{"range" => "east"}}, legal: legal)

    forged = Plug.Conn.Query.decode("demo[range]=west&demo[theme]=nope&demo[birds.sort]=secret")
    themes = Map.put(legal, "theme", Registry.themes(registry()) |> Enum.map(&elem(&1, 0)))

    {:ok, kept, dropped} = State.restore(east, Url, forged, legal: themes)

    assert dropped == [
             {[:state, "birds.sort"], {:not_allowed, "secret"}},
             {[:state, "range"], {:not_allowed, "west"}},
             {[:state, "theme"], {:not_allowed, "nope"}}
           ]

    # Each refused value keeps the state's value, and the rest of the view is restored.
    assert State.values(kept) == State.values(east)
    assert names(html(v, state: kept)) == ["Lear's", "Spix's"]

    # Without legal values, a values_from state's value isn't checked and isn't restored.
    assert {:ok, _state, [{[:state, "range"], {:unchecked, :values_from}}]} =
             State.restore(fresh, Url, %{"demo" => %{"range" => "east"}}, legal: %{})

    # restore/3 judges by type and values alone, as it always has.
    assert {:ok, west, []} = State.restore(fresh, Url, %{"demo" => %{"range" => "west"}})
    assert State.get(west, "range") == {:ok, "west"}

    # Its opts' faults, with nothing restored.
    assert State.restore(fresh, Url, %{}, :x) == {:error, [{[], {:type, :keyword}}]}
    assert State.restore(fresh, Url, %{}, at: 1) == {:error, [{[:at], :unknown_key}]}
    assert State.restore(fresh, Url, %{}, legal: 1) == {:error, [{[:legal], {:type, :map}}]}
  end

  @tag verifies: "controls-options"
  property "a control's options are the data's values, and the theme switch's the registry's themes" do
    check all(
            ranges <-
              list_of(member_of(~w(north south east west central)), min_length: 1, max_length: 30),
            max_runs: 25
          ) do
      rows =
        for {range, i} <- Enum.with_index(ranges),
            do: %{"name" => "b#{i}", "range" => range, "wingspan" => i}

      v = validated(rows)
      legal = legal(v, rows)
      data = ranges |> Enum.uniq() |> Enum.sort()
      assert legal["range"] == MapSet.new(data)

      for {mode, extra} <- [{:live, []}, {:socketless, [links: [to: &to/1]]}] do
        html =
          v
          |> Surface.render(
            [sources: sources(rows), now: @now, ceiling: 100, mode: mode] ++ extra
          )
          |> Phoenix.HTML.safe_to_string()

        offered = for {_name, _value, words} <- options(html, "range"), words != "All", do: words
        assert offered == data

        themes =
          for {_name, _value, words} <- options(html, "theme"), words != "Default", do: words

        assert themes ==
                 registry()
                 |> Registry.themes()
                 |> Enum.map(&String.replace(elem(&1, 0), "_", " "))
      end
    end
  end

  @tag verifies: "controls-legal-env"
  test "render reads the controls' legal values from the env, and without them render/2 reads them" do
    v = validated()
    legal = legal(v)
    fetched = Surface.fetch(v, env([]))

    # render/3 offers what legal: gives, as a set or a list; given none it offers nothing
    # unchecked, and the filter draws loading.
    given = v |> Surface.render(fetched, env(legal: legal)) |> Phoenix.HTML.safe_to_string()

    listed =
      v
      |> Surface.render(fetched, env(legal: %{"range" => ["south", "east"]}))
      |> Phoenix.HTML.safe_to_string()

    none = v |> Surface.render(fetched, env([])) |> Phoenix.HTML.safe_to_string()

    assert Enum.map(options(given, "range"), &elem(&1, 2)) == ["All", "central", "east", "south"]
    assert Enum.map(options(listed, "range"), &elem(&1, 2)) == ["All", "east", "south"]
    assert options(none, "range") == []
    assert none =~ "mw-drawn-loading"

    # render/2 and show/2 read them with the fetch's sources when the host gives none.
    assert html(v, []) == given
    {:ok, shown} = Surface.show(surface(), env(registry: registry()))
    assert Phoenix.HTML.safe_to_string(shown) == given

    # A source that can't answer leaves its control loading and the others offered.
    down = %{"birds" => {%Macaw.Test.Rows{mode: :undescribable}, nil}}

    broken =
      v |> Surface.render(sources: down, now: @now, ceiling: 100) |> Phoenix.HTML.safe_to_string()

    assert broken =~ "mw-drawn-loading"
    assert Enum.map(options(broken, "theme"), &elem(&1, 2)) |> length() == 6

    # A legal: cells/3 can't use is its fault by key.
    assert Surface.cells(v, fetched, env(legal: 1)) == {:error, [{[:legal], {:type, :map}}]}

    assert Surface.cells(v, fetched, env(legal: %{"range" => 1})) ==
             {:error, [{[:legal, "range"], {:type, :list}}]}
  end

  @tag verifies: "controls-kit"
  test "each control passes the component kit, its selects labeled and native" do
    for module <- [Sort, Filter, ThemeSwitch] do
      {:ok, declarations} = Component.declarations(module, %{})

      kit = [
        now: @now,
        fixtures: [%{}, %{settings: %{"label" => "Choose"}, events: declarations.events}]
      ]

      assert Conformance.check(module, kit) == [], "#{inspect(module)}"
    end

    # On a page, every select is native and named by its label, in each mode with events.
    v = validated()

    for extra <- [[mode: :live], [links: [to: &to/1]]] do
      page = doc(html(v, extra))
      selects = LazyHTML.query(page, "select")
      assert Enum.count(selects) == 4

      for select <- selects do
        [id] = LazyHTML.attribute(select, "id")

        assert [label] =
                 page |> LazyHTML.query(~s(label[for="#{id}"])) |> Enum.map(&LazyHTML.text/1)

        assert label != ""
      end

      refute html(v, extra) =~ "tabindex"
    end
  end

  @tag verifies: "controls-stylesheet"
  test "the controls' stylesheet has a rule for every class they emit, and its path is its address" do
    v = validated()

    emitted =
      for extra <- [[mode: :live], [links: [to: &to/1]], [mode: :print]],
          html = html(v, extra),
          [_, classes] <- Regex.scan(~r/class="([^"]*)"/, html),
          class <- String.split(classes),
          String.starts_with?(class, "mw-control"),
          uniq: true,
          do: class

    assert Enum.sort(emitted) ==
             ~w(mw-control mw-control-apply mw-control-choice mw-control-chosen mw-control-group mw-control-label mw-control-legend mw-control-select)

    for {module, css, path} <- [
          {Sort, Sort.stylesheet(), Sort.stylesheet_path()},
          {Filter, Filter.stylesheet(), Filter.stylesheet_path()},
          {ThemeSwitch, ThemeSwitch.stylesheet(), ThemeSwitch.stylesheet_path()}
        ] do
      for class <- emitted,
          do: assert(css =~ "." <> class, "#{inspect(module)}: no rule for #{class}")

      refute css =~ "url("
      refute css =~ "@import"
      refute css =~ ~r/:\s*#[0-9a-f]{3,6}[;}]/i, "a color that isn't a theme property"
      assert path == Macaw.Component.Stylesheet.path(css)
    end
  end
end

defmodule Macaw.ControlsCostTest do
  # A view control's render (spec/05 §6.7) costs its options' work. Not async: a count of
  # reductions wants no other test loading code beside it.
  use ExUnit.Case, async: false

  alias Macaw.{Registry, Surface}

  @now ~U[2026-11-19 12:00:00Z]

  defp to(params), do: "/demo?" <> Plug.Conn.Query.encode(params)

  # Measured 2026-11-23: a filter of 10 options cost 4,447 reductions live and 2,476 as a
  # GET form; each option more about 265 live (its event's payload encoded) and 60 as a
  # GET form (its text). Bounded at about 1.5 times, so a regression per option shows.
  @tag verifies: "controls-cost"
  test "a control's render costs a bounded count of reductions per option" do
    for {extra, bound} <- [{[mode: :live], 400}, {[links: [to: &to/1]], 100}] do
      {few, _} = cost(10, extra)
      {many, _} = cost(1_000, extra)
      per = (many - few) / 990

      assert per <= bound,
             "a filter cost #{per} reductions an option (#{few} for 10, #{many} for 1,000)"

      assert few <= 7_000, "a filter of 10 options cost #{few} reductions"
    end
  end

  defp cost(n, extra) do
    surface =
      Surface.build!("demo",
        state: %{"range" => %{type: :category, values_from: "birds.range"}},
        cells: [
          {"macaw.filter",
           name: "range",
           kind: :control,
           actions: [%{on: "filter", set: "range", value: {:event, :value}}]}
        ]
      )

    sources = %{"birds" => {%Macaw.Test.Birds{}, nil}}
    assert {:ok, v} = Surface.validate(surface, Registry.new!([Macaw.Builtin]), sources)
    legal = %{"range" => MapSet.new(1..n, &"r#{&1}")}
    env = [sources: sources, now: @now, ceiling: 100, legal: legal] ++ extra
    fetched = Surface.fetch(v, env)
    {:ok, cell} = Surface.cell(v, "range", fetched, env)
    assert length(cell.assigns.settings["choices"] |> hd() |> Map.fetch!("options")) == n
    Macaw.Test.Work.reductions(fn -> render(v, fetched, env) end)
  end

  # One control rendered as a runtime renders it: built by cell/4 and its markup written.
  defp render(v, fetched, env) do
    {:ok, cell} = Surface.cell(v, "range", fetched, env)

    cell.module.render(cell.kind, cell.assigns)
    |> Phoenix.HTML.Safe.to_iodata()
    |> IO.iodata_length()
  end
end
