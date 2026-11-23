defmodule Macaw.RowChangesTest do
  # A visitor's changes to a source's rows (spec/13 §3, spec/05 §6.8, #453): an overlay held
  # in the visitor's state at :session scope, never written to the source, read packed into
  # every fetch of it; the add form whose fields follow the source's schema, its refusals at
  # their fields; a remove control in each row; reset: all; and, with no socket, POST forms
  # through the one seam, Macaw.State.submit/4.
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Macaw.{Overlay, Registry, State, Surface}
  alias Macaw.Builtin.{AddForm, Table}
  alias Macaw.Component
  alias Macaw.Component.Conformance
  alias Macaw.Data.{Delivery, Event, Schema}
  alias Macaw.Data.Table, as: Packed
  alias Macaw.Overlay.Policy
  alias Macaw.State.Persistence.{Session, Url}

  @now ~U[2026-11-23 12:00:00Z]
  @registry Registry.new!([Macaw.Builtin, Macaw.Test.StatePackage])

  @schema Schema.new!(%{
            "name" => %{type: :text, identity: true},
            "range" => %{type: :category},
            "wingspan" => %{type: :number}
          })

  # A surface, built: an add or a remove action builds only where it is an effect.
  defp built(name, opts) do
    assert {:ok, surface} = Surface.build(name, opts)
    surface
  end

  # The overlay's API, there before it is called, so a run without it fails here.
  defp overlaid! do
    assert Code.ensure_loaded?(Overlay) and function_exported?(Overlay, :read, 4)
    assert Code.ensure_loaded?(Policy) and function_exported?(Policy, :new, 1)
  end

  defp sources(rows \\ nil), do: %{"birds" => {%Macaw.Test.Birds{rows: rows}, nil}}

  # Collpa's demo as a document: the filter, the add form, the start-over control and the
  # table with a remove control in each row.
  defp surface do
    built("demo",
      state: %{"range" => %{type: :category, values_from: "birds.range"}},
      cells: [
        {"macaw.filter",
         name: "range",
         kind: :control,
         actions: [%{on: "filter", set: "range", value: {:event, :value}}]},
        {"macaw.add_form", name: "add", kind: :control, actions: [%{on: "add", add: "birds"}]},
        {"macaw.reset",
         name: "start_over", kind: :control, actions: [%{on: "press", reset: :all}]},
        {"macaw.table",
         name: "birds",
         source: "birds",
         params: %{"range" => {:state, "range"}},
         settings: %{"identity" => "name", "remove" => "Remove"},
         actions: [%{on: "remove", remove: "birds"}]}
      ]
    )
  end

  defp validated do
    assert {:ok, validated} = Surface.validate(surface(), @registry, sources())
    validated
  end

  # The host's row rules: a macaw's wingspan is under two meters.
  defp rules(row) do
    if row["wingspan"] != nil and row["wingspan"] > 200,
      do: {:error, [{["wingspan"], "No macaw is that wide"}]},
      else: :ok
  end

  defp policy(extra \\ []),
    do: [rules: &rules/1, write: true, filters: %{"range" => "range"}] ++ extra

  defp state(visit \\ "v1", extra \\ []) do
    assert {:ok, state} =
             State.new(validated(),
               instances: %{session: visit},
               overlays: %{"birds" => policy(extra)}
             )

    state
  end

  defp event(instance, name, value \\ nil) do
    {:ok, event} =
      Event.new(name: name, instance: instance, value: value, initiator: :visitor, time: @now)

    event
  end

  defp add(state, row), do: State.apply(state, event("demo-add", "add", row))
  defp remove(state, name), do: State.apply(state, event("demo-birds", "remove", name))

  defp legal(rows \\ nil) do
    assert {:ok, legal} = Surface.legal(validated(), sources: sources(rows), now: @now)
    legal
  end

  defp html(state, extra \\ []) do
    validated()
    |> Surface.render(
      [sources: sources(), now: @now, ceiling: 100, state: state, legal: legal()] ++ extra
    )
    |> Phoenix.HTML.safe_to_string()
  end

  defp doc(html), do: LazyHTML.from_fragment(html)

  # The rows drawn, by their identity, read from each row's id.
  defp names(html) do
    for row <- html |> doc() |> LazyHTML.query("#demo-birds tbody tr"),
        [id] = LazyHTML.attribute(row, "id"),
        "demo-birds-r-" <> spelled = id,
        do: Base.url_decode64!(spelled, padding: false)
  end

  defp to(params), do: "/demo?" <> Plug.Conn.Query.encode(params)
  defp links(extra \\ []), do: [links: [to: &to/1, hidden: %{"_csrf_token" => "tok"}] ++ extra]

  @blue %{"name" => "Blue-throated", "range" => "north", "wingspan" => 85}

  # -- the host's policy ------------------------------------------------------------------

  @tag verifies: "overlay-policy"
  test "the policy is the host's, and set wrong it fails loudly by path" do
    overlaid!()

    assert {:ok, %{held: :visit, max: 100, filters: %{}}} =
             Policy.new(rules: &rules/1, write: false)

    assert Policy.new(rules: :nope, write: "yes", held: :disk, filters: [], max: 0, color: 1) ==
             {:error,
              [
                {[:color], :unknown_key},
                {[:filters], {:type, :map}},
                {[:held], {:enum, [:visit, :session]}},
                {[:max], {:type, :pos_integer}},
                {[:rules], :not_a_function},
                {[:write], {:type, :boolean}}
              ]}

    assert Policy.new(rules: &rules/1, write: true, filters: %{"range" => 3}) ==
             {:error, [{[:filters, "range"], {:type, :name}}]}

    assert Policy.new(:nope) == {:error, [{[], {:type, :keyword}}]}

    v = validated()
    assert State.new(v) == {:error, [{[:overlays, "birds"], :required}]}

    assert State.new(v, overlays: %{"birds" => policy(), "fish" => policy()}) ==
             {:error, [{[:overlays, "fish"], {:unknown_source, "fish"}}]}

    assert State.new(v, overlays: %{"birds" => [write: true]}) ==
             {:error, [{[:overlays, "birds", :rules], :required}]}

    assert State.new(v, overlays: %{"birds" => [rules: &rules/1, write: true]}) ==
             {:error, [{[:overlays, "birds", :filters, "range"], :required}]}

    assert State.new(v,
             overlays: %{
               "birds" => [
                 rules: &rules/1,
                 write: true,
                 filters: %{"range" => "zone", "color" => nil}
               ]
             }
           ) ==
             {:error,
              [
                {[:overlays, "birds", :filters, "color"], {:unknown_param, "color"}},
                {[:overlays, "birds", :filters, "range"], {:unknown_field, "zone"}}
              ]}

    assert State.new(v, overlays: []) == {:error, [{[:overlays], {:type, :map}}]}

    assert Surface.show(surface(), sources: sources(), registry: @registry, ceiling: 100) ==
             {:error, [{[:overlays, "birds"], :required}]}

    # A viewer the policy may not write is offered nothing, and a change sent is forbidden.
    closed = state("v1", write: false)
    page = html(closed, mode: :live)
    refute page =~ "mw-remove"
    refute page =~ "phx-submit"
    assert page =~ "Rows can&#39;t be changed here."
    assert add(closed, @blue) == {:error, [{[:overlay, "birds"], :forbidden}]}
    assert remove(closed, "Hyacinth") == {:error, [{[:overlay, "birds"], :forbidden}]}
  end

  # -- the overlay and its rows -------------------------------------------------------------

  defp overlay do
    overlaid!()
    {:ok, overlay} = Overlay.new("birds", @schema)
    overlay
  end

  defp policy!(extra \\ []) do
    overlaid!()
    {:ok, policy} = Policy.new(policy(extra))
    policy
  end

  @tag verifies: "overlay-add"
  test "a row is judged by the schema and then the host's rules, each refusal at its field" do
    assert {:ok, added} = Overlay.add(overlay(), @blue, policy!())
    assert Overlay.size(added) == 1
    assert [{["Blue-throated"], row}] = added.added
    assert Packed.rows!(row) == [@blue]

    assert Overlay.add(overlay(), :row, policy!()) == {:error, [{[:row], {:type, :map}}]}

    assert Overlay.add(
             overlay(),
             %{"wingspan" => "wide", "beak" => "hooked"},
             policy!()
           ) ==
             {:error,
              [
                {[:row, "beak"], :unknown_key},
                {[:row, "name"], :required},
                {[:row, "wingspan"], {:type, :number}}
              ]}

    # A category with declared values refuses one outside them.
    {:ok, closed} =
      Overlay.new(
        "birds",
        Schema.new!(%{
          "name" => %{type: :text, identity: true},
          "range" => %{type: :category, values: ["north", "south"]}
        })
      )

    assert Overlay.add(closed, %{"name" => "A", "range" => "west"}, policy!()) ==
             {:error, [{[:row, "range"], {:not_allowed, "west"}}]}

    assert Overlay.add(added, @blue, policy!()) ==
             {:error, [{[:row, "name"], {:duplicate, %{"name" => "Blue-throated"}}}]}

    assert Overlay.add(added, %{@blue | "name" => "Other"}, policy!(max: 1)) ==
             {:error, [{[:row], {:limit, :changes, 1}}]}

    assert Overlay.add(overlay(), %{@blue | "wingspan" => 300}, policy!()) ==
             {:error, [{[:row, "wingspan"], "No macaw is that wide"}]}

    for answer <- [:nope, {:error, []}, {:error, [:not_a_fault]}, {:ok, 1}] do
      assert Overlay.add(overlay(), @blue, policy!(rules: fn _row -> answer end)) ==
               {:error, [{[:row], {:rules, :answer}}]}
    end

    # The rules see only a typed row: a mistyped one never reaches them.
    me = self()
    spy = policy!(rules: fn row -> judged(me, row) end)
    assert {:error, _faults} = Overlay.add(overlay(), %{"name" => "A", "wingspan" => "x"}, spy)
    refute_received {:judged, _row}
    assert {:ok, _added} = Overlay.add(overlay(), %{"name" => "A", "wingspan" => 9}, spy)
    assert_received {:judged, %{"name" => "A", "wingspan" => 9, "range" => nil}}
  end

  defp judged(me, row) do
    send(me, {:judged, row})
    :ok
  end

  @tag verifies: "overlay-remove"
  test "removing drops an added row or holds a source row's identity, and the overlay round-trips as text" do
    {:ok, added} = Overlay.add(overlay(), @blue, policy!())
    assert {:ok, dropped} = Overlay.remove(added, "Blue-throated", policy!())
    assert Overlay.empty?(dropped)

    assert {:ok, removed} = Overlay.remove(added, %{"name" => "Hyacinth"}, policy!())
    assert removed.removed == %{["Hyacinth"] => %{"name" => "Hyacinth"}}
    assert Overlay.remove(removed, "Hyacinth", policy!()) == {:ok, removed}

    assert Overlay.remove(overlay(), %{}, policy!()) ==
             {:error, [{[:identity, "name"], :required}]}

    assert Overlay.remove(overlay(), 7, policy!()) ==
             {:error, [{[:identity, "name"], {:type, :text}}]}

    assert Overlay.remove(added, "Hyacinth", policy!(max: 1)) ==
             {:error, [{[:identity], {:limit, :changes, 1}}]}

    assert Overlay.clear(removed) == overlay()

    text = Overlay.dump(removed)

    assert text == %{
             "added" => [%{"name" => "Blue-throated", "range" => "north", "wingspan" => "85"}],
             "removed" => [%{"name" => "Hyacinth"}]
           }

    assert {:ok, ^removed, []} = Overlay.load(overlay(), text, policy!())

    assert Overlay.load(overlay(), "nope", policy!()) ==
             {:ok, overlay(), [{[], {:type, :overlay}}]}

    check all(
            added <-
              list_of(
                map(
                  list_of(
                    tuple({member_of(["name", "range", "wingspan", "x"]), string(:printable)})
                  ),
                  &Map.new/1
                )
              ),
            removed <-
              list_of(
                one_of([
                  map(
                    list_of(tuple({constant("name"), string(:printable)}), max_length: 1),
                    &Map.new/1
                  ),
                  integer()
                ])
              )
          ) do
      assert {:ok, loaded, dropped} =
               Overlay.load(overlay(), %{"added" => added, "removed" => removed}, policy!())

      assert is_list(dropped)

      for {_key, row} <- loaded.added,
          do: assert({:ok, _} = Overlay.add(overlay(), hd(Packed.rows!(row)), policy!()))
    end
  end

  # -- declaring and applying -------------------------------------------------------------

  @tag verifies: "overlay-actions"
  test "add and remove actions build, round-trip and are judged at validation" do
    s = surface()
    assert {:ok, ^s} = s |> Surface.to_map() |> Surface.from_map()
    assert {:ok, json} = Surface.to_json(s)
    assert json =~ ~s("add":"birds")
    assert json =~ ~s("remove":"birds")
    assert json =~ ~s("reset":{"$atom":"all"})
    assert Surface.from_json(json) == {:ok, s}

    at = [:cells, "add", :actions]

    assert {:error, faults} =
             Surface.build("demo",
               cells: [
                 {"macaw.add_form",
                  name: "add",
                  kind: :control,
                  actions: [
                    %{on: "add", add: ""},
                    %{on: "add", add: "birds", set: "x", value: {:event, :value}},
                    %{on: "add", add: "birds", remove: "birds"},
                    %{on: "add", remove: "birds", reset: :view},
                    %{add: "birds", extra: 1}
                  ]}
               ]
             )

    assert faults == [
             {at ++ [0, :add], {:type, :name}},
             {at ++ [1, :add], :one_effect},
             {at ++ [2, :add], :one_effect},
             {at ++ [3, :reset], :one_effect},
             {at ++ [4, :extra], :unknown_key},
             {at ++ [4, :on], :required}
           ]

    keyless = %{
      "birds" => {%Macaw.Test.Rows{schema: Schema.new!(%{"v" => %{type: :number}})}, nil}
    }

    assert {:error, faults} =
             built("demo",
               cells: [
                 {"macaw.add_form",
                  name: "add",
                  kind: :control,
                  actions: [%{on: "add", add: "fish"}, %{on: "add", add: "birds"}]},
                 {"macaw.table", name: "birds", source: "birds"}
               ]
             )
             |> Surface.validate(@registry, keyless)

    assert faults == [
             {at ++ [0, :add], {:unknown_source, "fish"}},
             {at ++ [1, :add], {:no_identity, "birds"}}
           ]

    v = validated()
    assert %{"birds" => %{cells: ["add", "birds"], description: %{schema: schema}}} = v.changes
    assert Schema.identity(schema) == ["name"]
  end

  @tag verifies: "overlay-actions"
  test "the wire reads an added row's time from ISO 8601 by the source's schema" do
    timed = Schema.new!(%{"name" => %{type: :text, identity: true}, "seen" => %{type: :time}})

    surface =
      built("log",
        cells: [
          {"macaw.add_form", name: "add", kind: :control, actions: [%{on: "add", add: "rows"}]},
          {"macaw.table", name: "rows", source: "rows"}
        ]
      )

    sources = %{"rows" => {%Macaw.Test.Rows{schema: timed, rows: []}, nil}}
    assert {:ok, v} = Surface.validate(surface, @registry, sources)

    payload =
      JSON.encode!(%{
        "instance" => "log-add",
        "name" => "add",
        "value" => %{"name" => "a", "seen" => "2026-11-23T10:00:00Z"}
      })

    assert {:ok, %Event{value: %{"seen" => ~U[2026-11-23 10:00:00Z]}}} =
             State.event(v, %{"mw" => payload}, @now)

    bad = String.replace(payload, "2026-11-23T10:00:00Z", "yesterday")

    assert State.event(v, %{"mw" => bad}, @now) ==
             {:error, [{[:value, "seen"], {:type, :time}}]}
  end

  @tag verifies: "overlay-visitor"
  test "a visitor's adds and removes show for that visitor only, and another sees the source" do
    one = state("v1")
    other = state("v2")

    assert {:ok, one, [{:overlay, "birds"}]} = add(one, @blue)
    assert {:ok, one, [{:overlay, "birds"}]} = remove(one, "Hyacinth")

    assert State.affected(one, [{:overlay, "birds"}]) ==
             %{fetch: [{"birds", "rows"}], render: ["add", "birds"]}

    assert names(html(one)) ==
             ["Scarlet", "Military", "Lear's", "Spix's", "Blue-throated"]

    assert names(html(other)) == Enum.map(Macaw.Test.Birds.rows(), & &1["name"])

    # Nothing reached the source: a fresh fetch of it holds its rows as they were.
    assert {:ok, delivery} = Macaw.Test.Birds.fetch(%Macaw.Test.Birds{}, request())
    assert length(Delivery.rows!(delivery)) == 5

    assert State.writes(one, event("demo-add", "add", @blue)) ==
             {:ok, [{:session, "v1", {:overlay, "birds"}}]}

    assert State.identity(one, {:overlay, "birds"}) ==
             {:ok, {:session, "v1", {:overlay, "birds"}}}

    assert State.identity(one, {:overlay, "fish"}) == :error

    # A process not holding the visit leaves the change to the visit's holder.
    assert {:ok, ^other, []} =
             State.apply(other, event("demo-add", "add", @blue), scopes: [:surface])
  end

  defp request do
    {:ok, request} = Macaw.Data.Source.Request.new(now: @now)
    request
  end

  # -- reading through the overlay ----------------------------------------------------------

  @tag verifies: "overlay-read"
  test "the overlaid table is filtered, sorted and cut with the source's, and its values are legal" do
    {:ok, state, _} = add(state(), @blue)
    {:ok, state, _} = add(state, %{"name" => "Glaucous", "range" => "south", "wingspan" => 70})
    {:ok, state, _} = remove(state, "Hyacinth")

    # The filter by range selects the added rows by their field, as the source does its own.
    legal = Map.update!(legal(), "range", &MapSet.put(&1, "north"))
    {:ok, south, _} = State.apply(state, event("demo-range", "filter", "south"), legal: legal)
    assert names(html(south)) == ["Glaucous"]
    {:ok, north, _} = State.apply(state, event("demo-range", "filter", "north"), legal: legal)
    assert names(html(north)) == ["Blue-throated"]

    # The added row's new value is offered by the filter and taken without legal: holding it.
    assert html(state, mode: :live) =~ "&quot;value&quot;:&quot;north&quot;"

    assert {:ok, _north, _} =
             State.apply(state, event("demo-range", "filter", "north"), legal: legal())

    # Sorted among the source's rows, and cut to the budget with them.
    {:ok, sorted, _} =
      State.apply(state, event("demo-birds", "sort", %{"sort" => "wingspan", "order" => "asc"}))

    assert names(html(sorted)) ==
             ["Glaucous", "Blue-throated", "Spix's", "Military", "Scarlet", "Lear's"]

    overlay = state.overlays["birds"]
    table = Packed.from!(Macaw.Test.Birds.rows(), types: types())

    for {filters, params, expected} <- [
          {%{"range" => "range"}, %{"range" => ["south", "north"]}, 6},
          {%{"range" => nil}, %{"range" => "east"}, 6},
          {%{"range" => "range"}, %{"range" => "east"}, 4}
        ] do
      assert {:ok, read} = Overlay.read(overlay, table, filters, params)
      assert Packed.size(read) == expected
    end

    # The faults: columns the overlay doesn't share, and a source's table laid by its window.
    other = Packed.from!([%{"name" => "a"}], types: %{"name" => :text})

    assert {:error, [{[:overlay], {:columns, _, [{"name", :text}]}}]} =
             Overlay.read(overlay, other, %{}, %{})

    assert Overlay.read(Overlay.clear(overlay), other, %{}, %{}) == {:ok, other}
  end

  defp types, do: %{"name" => :text, "range" => :category, "wingspan" => :number}

  @tag verifies: "overlay-read"
  test "the budget asked for grows by the rows removed, and the whole is finished as one" do
    rows = for i <- 1..50, do: %{"t" => @now, "v" => i, "host" => "h#{i}"}
    sources = %{"s" => {%Macaw.Test.Rows{rows: rows, notify: self(), name: "s"}, nil}}

    surface =
      built("budget",
        cells: [
          {"macaw.table",
           name: "s",
           source: "s",
           settings: %{"identity" => "host", "remove" => "Remove"},
           actions: [%{on: "remove", remove: "s"}]}
        ]
      )

    {:ok, v} = Surface.validate(surface, @registry, sources)
    {:ok, state} = State.new(v, overlays: %{"s" => [rules: &rules/1, write: true]})
    {:ok, state, _} = State.apply(state, event("budget-s", "remove", "h1"))
    {:ok, state, _} = State.apply(state, event("budget-s", "remove", "h2"))

    page =
      v
      |> Surface.render(sources: sources, now: @now, ceiling: 100, state: state)
      |> Phoenix.HTML.safe_to_string()

    # The table's budget is 32 rows; two removed, the source is asked for 34, so 32 show.
    assert_received {:fetched, "s", 34, _params}
    shown = for row <- page |> doc() |> LazyHTML.query("tbody tr"), do: row
    assert length(shown) == 32
    refute page =~ "Remove h1\""
    refute page =~ "Remove h2\""
    assert page =~ "Remove h34\""
  end

  @tag verifies: "overlay-read"
  property "retracting by the identity's buffers is retracting by Table.apply/2" do
    overlaid!()

    check all(
            form <- member_of([:text, :number, :category]),
            names <- map(nonempty(list_of(identity(form), max_length: 40)), &Enum.uniq/1),
            picked <- list_of(member_of(names ++ ["absent", 999_999])),
            blanks <- integer(0..3)
          ) do
      type = if form == :number, do: :number, else: form
      schema = Schema.new!(%{"id" => %{type: type, identity: true}, "v" => %{type: :number}})
      {:ok, overlay} = Overlay.new("s", schema)
      policy = policy!(filters: %{})

      overlay =
        Enum.reduce(picked, overlay, fn name, acc ->
          case Overlay.remove(acc, name, policy) do
            {:ok, next} -> next
            {:error, _} -> acc
          end
        end)

      ids = names ++ List.duplicate(nil, blanks)
      table = Packed.new!([{"id", type, ids}, {"v", :number, Enum.map(ids, fn _ -> 1 end)}])

      {:ok, read} = Overlay.read(overlay, table, %{}, %{})

      change = %{
        insert: [],
        retract: Map.values(overlay.removed),
        replace: [],
        schema: schema,
        settled: nil,
        thinned: false
      }

      {expected, _, _} = Packed.apply(table, change)
      assert Packed.rows!(read) == Packed.rows!(expected)
    end
  end

  # An identity of a column's form: text with the empty string among it, or an integer,
  # negative ones too, whose bytes overlap their neighbors'.
  defp identity(:number), do: integer(-300..300)
  defp identity(_text), do: one_of([string(:alphanumeric, max_length: 3), constant("")])

  # -- with no socket ---------------------------------------------------------------------

  # What a browser sends submitting a form: its hidden inputs, its fields and the button.
  defp form_params(form, fields \\ %{}) do
    hidden =
      for input <- LazyHTML.query(form, ~s(input[type="hidden"])),
          into: %{},
          do: {hd(LazyHTML.attribute(input, "name")), hd(LazyHTML.attribute(input, "value"))}

    row = for {name, value} <- fields, into: %{}, do: {name, value}
    if row == %{}, do: hidden, else: Map.put(hidden, "mw-row", row)
  end

  @tag verifies: "overlay-post"
  test "with no socket the add form and the remove controls are POST forms through submit/4" do
    v = validated()
    page = doc(html(state(), links()))

    [add] = page |> LazyHTML.query("#demo-add form") |> Enum.to_list()
    assert LazyHTML.attribute(add, "method") == ["post"]
    assert LazyHTML.attribute(add, "action") == ["/demo?"]
    params = form_params(add, %{"name" => "Red-fronted", "range" => "west", "wingspan" => "70"})
    assert params["_csrf_token"] == "tok"
    refute Map.has_key?(params, "mw-changes")

    # The host's POST: a fresh state, its view restored from the query, the form applied.
    assert {:ok, added, [{:overlay, "birds"}]} =
             State.submit(state(), v, params, now: @now, legal: legal())

    assert "Red-fronted" in names(html(added))

    # The next page carries the change in every POST form, and a remove button sends its row.
    page = doc(html(added, links()))
    [form] = page |> LazyHTML.query("form.mw-remove-form") |> Enum.to_list()
    [id] = LazyHTML.attribute(form, "id")

    [button] =
      page
      |> LazyHTML.query(~s(button[form="#{id}"][aria-label="Remove Hyacinth"]))
      |> Enum.to_list()

    params = Map.put(form_params(form), "mw", hd(LazyHTML.attribute(button, "value")))
    assert params["mw-changes"] =~ "Red-fronted"

    assert {:ok, removed, [{:overlay, "birds"}]} = State.submit(state(), v, params, now: @now)
    assert names(html(removed)) == ["Scarlet", "Military", "Lear's", "Spix's", "Red-fronted"]

    # A refused row comes back with its text and its faults at their fields.
    params = form_params(add, %{"name" => "", "wingspan" => "wide"})

    assert {:refused, refused, faults} = State.submit(state(), v, params, now: @now)
    assert faults == [{[:row, "name"], :required}, {[:row, "wingspan"], {:type, :number}}]
    page = html(refused, links())
    assert page =~ ~s(value="wide")
    assert page =~ "wingspan must be a number"
    assert page =~ "name is required"

    params = form_params(add, %{"name" => "Giant", "wingspan" => "250"})

    assert {:refused, _refused, [{[:row, "wingspan"], "No macaw is that wide"}]} =
             State.submit(state(), v, params, now: @now)

    # With no links the live form renders, inert until the socket connects.
    assert html(state()) =~ ~s(phx-submit="mw-submit")
    assert State.submit_event() == "mw-submit"

    # What can't be read is a fault, never a raise.
    assert State.submit(state(), v, %{}, now: @now) == {:error, [{[], {:type, :event_params}}]}
    assert State.submit(state(), v, params, []) == {:error, [{[:now], :required}]}
    assert State.submit(state(), v, params, :x) == {:error, [{[], {:type, :keyword}}]}

    assert State.submit(state(), v, params, now: 1, on: 2) ==
             {:error, [{[:now], {:type, :time}}, {[:on], :unknown_key}]}

    to_row = Map.put(params, "mw", ~s({"instance":"demo-range","name":"filter"}))

    assert State.submit(state(), v, to_row, now: @now) ==
             {:error, [{["mw-row"], {:no_add, "filter"}}]}

    assert Surface.show(surface(),
             sources: sources(),
             registry: @registry,
             ceiling: 100,
             state: state(),
             links: [to: &to/1, hidden: [1]]
           ) == {:error, [{[:links, :hidden], {:type, :map}}]}
  end

  @tag verifies: "overlay-carried"
  test "carried changes are judged again, and held :session they persist through the session alone" do
    v = validated()
    {:ok, added, _} = add(state(), @blue)
    {:ok, added, _} = remove(added, "Hyacinth")
    carried = State.Changes.dump(added, [:visit])

    params = %{"mw" => ~s({"instance":"demo-start_over","name":"press"}), "mw-changes" => carried}
    # The carried changes come back, judged, before the event: here a reset taking them back.
    assert {:ok, reset, [{:overlay, "birds"} | _]} = State.submit(state(), v, params, now: @now)
    assert Overlay.empty?(reset.overlays["birds"])

    forged =
      JSON.encode!(%{
        "birds" => %{
          "added" => [
            %{"name" => "Giant", "wingspan" => "900"},
            %{"name" => "Fine", "wingspan" => "80"},
            %{"wingspan" => "x"}
          ],
          "removed" => [%{"name" => "Scarlet"}]
        },
        "fish" => %{"added" => [], "removed" => []}
      })

    assert {:ok, loaded, dropped} = State.Changes.load(state(), forged, [:visit])

    assert dropped == [
             {[:overlays, "birds", :added, 0, :row, "wingspan"], "No macaw is that wide"},
             {[:overlays, "birds", :added, 2, :row, "name"], :required},
             {[:overlays, "birds", :added, 2, :row, "wingspan"], {:type, :number}},
             {[:overlays, "fish"], {:unknown_source, "fish"}}
           ]

    assert names(html(loaded)) == ["Hyacinth", "Military", "Lear's", "Spix's", "Fine"]

    for {text, fault} <- [
          {"nope", :json},
          {"[1]", {:type, :map}},
          {String.duplicate("x", 70_000), {:limit, :bytes, 65_536, 70_000}}
        ] do
      assert {:ok, same, [{[:overlays], ^fault}]} = State.Changes.load(state(), text, [:visit])
      assert same == state()
    end

    # A plain GET of the page carries nothing: a reload starts from the source.
    assert names(html(state())) == Enum.map(Macaw.Test.Birds.rows(), & &1["name"])

    # Held :session, the session keeps them, and a URL never does.
    held = state("v1", held: :session)
    {:ok, held, _} = add(held, @blue)
    session = State.persist(held, Session, %{"other" => "kept"})
    assert %{"other" => "kept", "demo:changes" => %{"overlays" => _text}} = session
    assert State.persist(held, Url, %{}) == %{}
    assert {:ok, restored, []} = State.restore(state("v1", held: :session), Session, session)
    assert restored.overlays == held.overlays
    assert State.Changes.dump(held, [:visit]) == nil

    # Cleared, the session's key goes, so the next visit starts from the source.
    {:ok, cleared, _, []} = State.reset(held, :all)
    assert State.persist(cleared, Session, session) == %{"other" => "kept"}
  end

  # -- reset: all -------------------------------------------------------------------------

  @tag verifies: "overlay-reset"
  test "reset: all takes the view and the data back to where the page started" do
    fresh = state()
    {:ok, changed, _} = add(fresh, @blue)
    {:ok, changed, _} = remove(changed, "Hyacinth")

    {:ok, changed, _} =
      State.apply(changed, event("demo-range", "filter", "east"), legal: legal())

    {:ok, changed, _} =
      State.apply(
        changed,
        event("demo-birds", "sort", %{"sort" => "wingspan", "order" => "desc"})
      )

    assert {:ok, ^fresh, moved} = State.apply(changed, event("demo-start_over", "press"))
    assert moved == [{:overlay, "birds"}, "birds.order", "birds.sort", "range"]
    assert names(html(fresh)) == Enum.map(Macaw.Test.Birds.rows(), & &1["name"])

    assert {:ok, ^fresh, ^moved, []} = State.reset(changed, :all)

    assert {:ok, writes} = State.writes(changed, event("demo-start_over", "press"))
    assert {:session, "v1", {:overlay, "birds"}} in writes
    assert {:surface, "demo", "range"} in writes

    assert {:ok, ^fresh, []} = State.apply(fresh, event("demo-start_over", "press"))
  end

  # -- the controls -----------------------------------------------------------------------

  @tag verifies: "changes-declares"
  test "the add form and the table's remove are declared built-ins" do
    assert AddForm in Macaw.Builtin.__members__()
    assert {:ok, %{name: "macaw.add_form", kinds: [:control]}} = Component.info(AddForm)

    assert {:ok, %{"label" => %{default: "Add a row"}, "submit" => %{default: "Add"}}} =
             Component.parameters(AddForm)

    assert {:ok, declarations} = Component.declarations(AddForm, %{})
    assert declarations.events == ["add"]
    assert declarations.actions == []

    assert {:ok, %{"remove" => %{type: :text, default: ""}}} = Component.parameters(Table)
    assert {:ok, table} = Component.declarations(Table, %{})
    assert "remove" in table.events
  end

  @tag verifies: "changes-add-form"
  test "the add form's fields are the schema's, and refusals show at their fields" do
    page = doc(html(state(), mode: :live))
    [form] = page |> LazyHTML.query("#demo-add form") |> Enum.to_list()
    assert LazyHTML.attribute(form, "phx-submit") == ["mw-submit"]

    inputs = for i <- LazyHTML.query(form, ".mw-add-input"), do: hd(LazyHTML.attribute(i, "name"))
    assert inputs == ["mw-row[name]", "mw-row[range]", "mw-row[wingspan]"]
    assert [_required] = LazyHTML.query(form, "input[required]") |> Enum.to_list()

    [payload] = form |> LazyHTML.query(~s(input[name="mw"])) |> LazyHTML.attribute("value")
    assert JSON.decode!(payload) == %{"instance" => "demo-add", "name" => "add"}

    # A category with declared values is a select of them.
    closed =
      Schema.new!(%{
        "name" => %{type: :text, identity: true, label: "Name"},
        "range" => %{type: :category, values: ["north", "south"]}
      })

    surface =
      built("x",
        cells: [
          {"macaw.add_form", name: "add", kind: :control, actions: [%{on: "add", add: "r"}]},
          {"macaw.table", name: "r", source: "r"}
        ]
      )

    sources = %{"r" => {%Macaw.Test.Rows{schema: closed, rows: []}, nil}}
    {:ok, v} = Surface.validate(surface, @registry, sources)
    {:ok, s} = State.new(v, overlays: %{"r" => [rules: &rules/1, write: true]})
    page = Surface.render(v, sources: sources, now: @now, ceiling: 10, state: s, mode: :live)
    page = page |> Phoenix.HTML.safe_to_string() |> doc()
    options = for o <- LazyHTML.query(page, "select option"), do: LazyHTML.text(o)
    assert options == ["", "north", "south"]
    assert page |> LazyHTML.query("label") |> Enum.map(&LazyHTML.text/1) |> hd() == "Name"

    # Refused: the text kept, each fault at its field, linked and summarized.
    params = %{
      "mw" => ~s({"instance":"demo-add","name":"add"}),
      "mw-row" => %{"name" => "Giant", "wingspan" => "250"}
    }

    {:refused, refused, _} = State.submit(state(), validated(), params, now: @now)
    page = doc(html(refused, mode: :live))
    [input] = page |> LazyHTML.query(~s(input[name="mw-row[wingspan]"])) |> Enum.to_list()
    assert LazyHTML.attribute(input, "aria-invalid") == ["true"]
    assert LazyHTML.attribute(input, "value") == ["250"]
    [described] = LazyHTML.attribute(input, "aria-describedby")
    assert page |> LazyHTML.query("##{described}") |> LazyHTML.text() == "No macaw is that wide"
    [summary] = page |> LazyHTML.query(~s(.mw-add-summary[role="alert"])) |> Enum.to_list()
    [id] = LazyHTML.attribute(input, "id")

    assert summary |> LazyHTML.query(~s(a[href="##{id}"])) |> LazyHTML.text() ==
             "No macaw is that wide"

    # Taken, the feedback clears.
    params = put_in(params, ["mw-row", "wingspan"], "90")
    {:ok, taken, _} = State.submit(refused, validated(), params, now: @now)
    refute html(taken, mode: :live) =~ "mw-add-summary"

    # Where nothing can be added, the closed note alone.
    for extra <- [[mode: :neutral], [mode: :print]] do
      page = html(state(), extra)
      refute page =~ "<form class=\"mw-add\""
      assert page =~ "mw-add-note"
    end
  end

  @tag verifies: "changes-remove-control"
  test "each row's remove control is named by its identity and sends its row's removal" do
    v = validated()
    page = doc(html(state(), mode: :live))
    buttons = page |> LazyHTML.query("td.mw-remove button") |> Enum.to_list()
    labels = Enum.flat_map(buttons, &LazyHTML.attribute(&1, "aria-label"))
    assert labels == Enum.map(Macaw.Test.Birds.rows(), &"Remove #{&1["name"]}")

    [payload] = hd(buttons) |> LazyHTML.attribute("phx-value-mw")
    assert {:ok, event} = State.event(v, %{"mw" => payload}, @now)
    assert {event.name, event.value, event.identity} == {"remove", "Hyacinth", nil}
    assert {:ok, gone, _} = State.apply(state(), event)
    refute "Hyacinth" in names(html(gone))

    # None with no words, no identity, or a viewer who may not write.
    refute html(state("v1", write: false), mode: :live) =~ "mw-remove"

    for settings <- [%{"identity" => "name"}, %{"remove" => "Remove"}] do
      surface =
        built("demo",
          cells: [
            {"macaw.table",
             name: "birds",
             source: "birds",
             settings: settings,
             actions: [%{on: "remove", remove: "birds"}]}
          ]
        )

      {:ok, v} = Surface.validate(surface, @registry, sources())
      {:ok, s} = State.new(v, overlays: %{"birds" => policy()})
      page = Surface.render(v, sources: sources(), now: @now, ceiling: 10, state: s, mode: :live)
      refute Phoenix.HTML.safe_to_string(page) =~ "mw-remove"
    end

    # Socketless with links: one POST form after the table, each button submitting it.
    page = doc(html(state(), links()))
    assert [form] = page |> LazyHTML.query("#demo-birds form.mw-remove-form") |> Enum.to_list()
    [id] = LazyHTML.attribute(form, "id")
    buttons = page |> LazyHTML.query(~s(button[form="#{id}"])) |> Enum.to_list()
    assert length(buttons) == 5

    for button <- buttons do
      [label] = LazyHTML.attribute(button, "aria-label")
      [payload] = LazyHTML.attribute(button, "value")
      {:ok, event} = State.event(v, %{"mw" => payload}, @now)
      assert label == "Remove " <> event.value
    end
  end

  @tag verifies: "changes-kit"
  test "the add form and a table with remove controls pass the kit, labeled and named" do
    assert Conformance.check(AddForm,
             now: @now,
             fixtures: [%{}, %{settings: %{"label" => "Add a bird"}, events: ["add"]}]
           ) == []

    rows =
      Delivery.new!([%{"host" => "a", "ms" => 1}], types: %{"host" => :category, "ms" => :number})

    assert Conformance.check(Table,
             now: @now,
             fixtures: [
               %{
                 settings: %{"identity" => "host", "remove" => "Remove"},
                 deliveries: %{"rows" => rows},
                 events: ["sort", "select", "remove"]
               }
             ]
           ) == []

    for extra <- [[mode: :live], links()] do
      page = doc(html(state(), extra))

      for input <- LazyHTML.query(page, ".mw-add-input") do
        [id] = LazyHTML.attribute(input, "id")
        assert [_label] = page |> LazyHTML.query(~s(label[for="#{id}"])) |> Enum.to_list()
      end

      for button <- LazyHTML.query(page, "button") do
        name = Enum.join(LazyHTML.attribute(button, "aria-label")) <> LazyHTML.text(button)
        assert String.trim(name) != ""
      end

      refute html(state(), extra) =~ "tabindex"
    end

    {:refused, refused, _} =
      State.submit(
        state(),
        validated(),
        %{"mw" => ~s({"instance":"demo-add","name":"add"}), "mw-row" => %{}},
        now: @now
      )

    emitted =
      for extra <- [[mode: :live], links(), [mode: :print]],
          s <- [state(), refused],
          [_, classes] <- Regex.scan(~r/class="([^"]*)"/, html(s, extra)),
          class <- String.split(classes),
          String.starts_with?(class, "mw-add"),
          uniq: true,
          do: class

    assert Enum.sort(emitted) ==
             ~w(mw-add mw-add-error mw-add-field mw-add-group mw-add-input mw-add-label mw-add-note mw-add-submit mw-add-summary)

    css = AddForm.stylesheet()
    for class <- emitted, do: assert(css =~ "." <> class, "no rule for #{class}")
    refute css =~ "url("
    refute css =~ "@import"
    refute css =~ ~r/:\s*#[0-9a-f]{3,6}[;}]/i
    assert AddForm.stylesheet_path() == Macaw.Component.Stylesheet.path(css)
    assert Table.stylesheet() =~ ".mw-table .mw-remove"
    assert Table.stylesheet() =~ ".mw-table .mw-hidden"
  end

  # -- reset: all with no socket, the reset control, and the visitor's own values ------------

  @tag verifies: "overlay-reset-socketless"
  test "with no socket a reset: all POST clears the session's changes and restores the starting page" do
    v = validated()

    # One request: rows added and removed, held :session, and the view sorted.
    {:ok, held, _} = add(state("v1", held: :session), @blue)
    {:ok, held, _} = remove(held, "Hyacinth")

    {:ok, held, _} =
      State.apply(held, event("demo-birds", "sort", %{"sort" => "wingspan", "order" => "desc"}))

    session = State.persist(held, Session, %{})
    query = State.persist(held, Url, %{})
    assert %{"demo:changes" => _} = session

    # The next page, restored as a host restores it, renders the reset as a POST form.
    {:ok, page_state, []} = State.restore(state("v1", held: :session), Session, session)
    {:ok, page_state, []} = State.restore(page_state, Url, query, legal: legal())
    assert names(html(page_state)) == ["Lear's", "Scarlet", "Military", "Spix's", "Blue-throated"]

    page = doc(html(page_state, links(params: query)))
    assert [form] = page |> LazyHTML.query("#demo-start_over form") |> Enum.to_list()
    assert LazyHTML.attribute(form, "method") == ["post"]
    assert page |> LazyHTML.query("#demo-start_over a") |> Enum.to_list() == []

    # The POST: a fresh state restored from the session and the query, the form applied.
    {:ok, posted, []} = State.restore(state("v1", held: :session), Session, session)
    {:ok, posted, []} = State.restore(posted, Url, query, legal: legal())
    assert {:ok, reset, changed} = State.submit(posted, v, form_params(form), now: @now)
    assert {:overlay, "birds"} in changed

    assert reset == state("v1", held: :session)
    assert names(html(reset)) == Enum.map(Macaw.Test.Birds.rows(), & &1["name"])
    assert State.persist(reset, Session, session) == %{}
    assert State.persist(reset, Url, query) == %{}

    # reset: view moves only the URL's state, and stays a link.
    viewed =
      built("view",
        cells: [
          {"macaw.reset", name: "back", kind: :control, actions: [%{on: "press", reset: :view}]},
          {"macaw.table", name: "birds", source: "birds"}
        ]
      )

    {:ok, vv} = Surface.validate(viewed, @registry, sources())
    {:ok, vs} = State.new(vv)

    link =
      vv
      |> Surface.render([sources: sources(), now: @now, ceiling: 10, state: vs] ++ links())
      |> Phoenix.HTML.safe_to_string()

    assert link =~ ~s(<a class="mw-reset" href="/demo?">)

    # A write has no link: the table's sort header still does, while a reset: all with
    # changes to take back, an add and a remove don't.
    page = html(page_state, links(params: query))
    assert page =~ ~s(<a href="/demo?)
    refute page =~ ~s(<a class="mw-reset")
  end

  @tag verifies: "reset-control"
  test "the reset control is a button live, a POST for reset: all and a link for reset: view with no socket" do
    assert Macaw.Builtin.Reset in Macaw.Builtin.__members__()
    assert {:ok, %{name: "macaw.reset", kinds: [:control]}} = Component.info(Macaw.Builtin.Reset)

    assert {:ok, %{"label" => %{default: "Start over"}}} =
             Component.parameters(Macaw.Builtin.Reset)

    assert Conformance.check(Macaw.Builtin.Reset,
             now: @now,
             fixtures: [%{}, %{settings: %{"label" => "Begin again"}, events: ["press"]}]
           ) == []

    live = doc(html(state(), mode: :live))
    [button] = live |> LazyHTML.query("#demo-start_over button") |> Enum.to_list()
    [payload] = LazyHTML.attribute(button, "phx-value-mw")
    assert JSON.decode!(payload) == %{"instance" => "demo-start_over", "name" => "press"}

    socketless = html(state(), links())
    assert socketless =~ ~s(<form class="mw-reset-form" method="post")
    print = html(state(), mode: :print)
    assert print =~ ~s(<span class="mw-reset">Start over</span>)

    css = Macaw.Builtin.Reset.stylesheet()

    for page <- [html(state(), mode: :live), socketless, print],
        [_, classes] <- Regex.scan(~r/class="([^"]*)"/, page),
        class <- String.split(classes),
        String.starts_with?(class, "mw-reset"),
        do: assert(css =~ "." <> class, "no rule for #{class}")

    refute css =~ "url("
    refute css =~ "@import"
    assert Macaw.Builtin.Reset.stylesheet_path() == Macaw.Component.Stylesheet.path(css)
  end

  @tag verifies: "overlay-own-values"
  test "the filter offers a visitor's own added values, and never another visitor's" do
    {:ok, mine, _} = add(state("v1"), @blue)
    other = state("v2")
    north = ~s(&quot;value&quot;:&quot;north&quot;)

    assert html(mine, mode: :live) =~ north

    assert {:ok, _filtered, ["range"]} =
             State.apply(mine, event("demo-range", "filter", "north"), legal: legal())

    refute html(other, mode: :live) =~ north

    assert State.apply(other, event("demo-range", "filter", "north"), legal: legal()) ==
             {:error, [{[:state, "range"], {:not_allowed, "north"}}]}
  end
end

defmodule Macaw.RowChangesCostTest do
  # Reading through a visitor's overlay (spec/13 §3.4) costs the source's buffers, never its
  # rows: no row is decoded and no chunk copied. Not async: a count of reductions wants no
  # other test loading code beside it.
  use ExUnit.Case, async: false

  alias Macaw.Overlay
  alias Macaw.Overlay.Policy
  alias Macaw.Data.{Schema, Table}
  alias Macaw.Test.Work

  @schema Schema.new!(%{
            "name" => %{type: :text, identity: true},
            "range" => %{type: :category},
            "wingspan" => %{type: :number}
          })

  defp table(n) do
    Table.new!([
      {"name", :text, Enum.map(1..n, &"bird-#{&1}")},
      {"range", :category, Enum.map(1..n, &Enum.at(~w(north south east), rem(&1, 3)))},
      {"wingspan", :number, Enum.to_list(1..n)}
    ])
  end

  # Measured 2026-11-23: on 100,000 rows the read cost 11,135 reductions (0.11 a row, the
  # scan of the identity's bytes), decoding the identity column with fold_column/4 about
  # 1,000,000 (10 a row), and Table.apply/2's retraction 1,079,365.
  @tag verifies: "overlay-read-cost"
  test "reading through an overlay costs the source's buffers, never its rows" do
    assert Code.ensure_loaded?(Overlay) and function_exported?(Overlay, :read, 4)

    {:ok, policy} =
      Policy.new(rules: fn _row -> :ok end, write: true, filters: %{"range" => "range"})

    {:ok, overlay} = Overlay.new("birds", @schema)

    {:ok, overlay} =
      Overlay.add(overlay, %{"name" => "Blue", "range" => "north", "wingspan" => 90}, policy)

    {:ok, overlay} = Overlay.remove(overlay, "bird-77777", policy)
    {:ok, overlay} = Overlay.remove(overlay, "bird-54321", policy)

    big = table(100_000)

    {read, {:ok, result}} =
      Work.reductions(fn -> Overlay.read(overlay, big, policy.filters, %{"range" => "north"}) end)

    {decode, _} =
      Work.reductions(fn -> Table.fold_column(big, "name", 0, fn _v, n -> n + 1 end) end)

    assert Table.size(result) == 100_000 - 2 + 1
    assert read * 20 < decode, "the read cost #{read} reductions, decoding #{decode}"
    assert read / 100_000 < 0.5, "the read cost #{read / 100_000} reductions a row"

    # Every chunk the read table reads is the source's or the overlay's: nothing is copied.
    held =
      for {chunk, _first, _count} <-
            Table.chunks(big) ++ Enum.flat_map(overlay.added, fn {_k, t} -> Table.chunks(t) end),
          into: MapSet.new(),
          do: chunk

    for {chunk, _first, _count} <- Table.chunks(result), do: assert(MapSet.member?(held, chunk))
  end
end
