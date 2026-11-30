defmodule Macaw.Definition.NeverRaiseTest do
  @moduledoc """
  The definition readers read untrusted documents (spec/15 §4), moved from macaw_data with
  them (#480, #484): over generated malformed input each answers `{:ok, value}` or
  `{:error, faults}`, never raising, and its `!` twin raises `ArgumentError` exactly where
  it answers faults; an improper list in a valid input, at every position, is answered;
  and reading a document makes no atom of its names.
  """
  use ExUnit.Case, async: true
  use ExUnitProperties

  import Macaw.Test.Atoms

  alias Macaw.Data.{Delivery, Schema}
  alias Macaw.Data.Source.{Description, Request, Signal, Static}
  alias Macaw.Definition.Derived, as: DerivedForm
  alias Macaw.Definition.Schema, as: SchemaForm
  alias Macaw.Definition.Static, as: StaticForm

  @moduletag :capture_log

  # -- no atom ------------------------------------------------------------------------------

  @tag verifies: "definition-untrusted"
  test "reading a schema's JSON makes no atom, of a name, a state, a role or an unknown word" do
    [name, state, label, other, word, key] = names = for _ <- 1..6, do: fresh()

    SchemaForm.from_json(
      ~s([["#{name}",{"type":"category","order":["#{state}"],"status":[["x","#{label}"]]}],) <>
        ~s(["#{other}",{"type":"#{word}","#{key}":1}]])
    )

    assert made(names) == []
  end

  @tag verifies: "definition-untrusted"
  test "an entry's color is read as no color: refused at its path, making no atom" do
    [color, ramp, tag] = names = for _ <- 1..3, do: fresh()

    entries =
      [
        ~s({"value":"a","color":{"$color":"#{color}"}}),
        ~s({"value":"b","color":{"$ramp":["#{ramp}",0.5]}}),
        ~s({"value":"c","color":{"$#{tag}":"#{color}"}})
      ]
      |> Enum.join(",")

    # A schema holds no color: every entry's color is refused by name.
    assert {:error, faults} =
             SchemaForm.from_json(~s([["s",{"type":"category","values":[#{entries}]}]]))

    assert Enum.map(faults, &elem(&1, 0)) == for(i <- 0..2, do: ["s", :values, i, "color"])
    assert made(names) == []
  end

  # -- improper lists, at every position -------------------------------------------------------

  # Each list in a term made improper, one at a time: a term per position. A struct is
  # whole: its lists are its own, read by what built it.
  defp improper(term), do: term |> positions() |> Enum.map(& &1.(:improper))

  defp positions(list) when is_list(list) and list != [] do
    [fn tail -> ended(list, tail) end | within_list(list)]
  end

  defp positions(%_{}), do: []

  defp positions(map) when is_map(map) do
    for {key, value} <- map, at <- positions(value) do
      fn tail -> Map.put(map, key, at.(tail)) end
    end
  end

  defp positions(tuple) when is_tuple(tuple) do
    for i <- 0..(tuple_size(tuple) - 1)//1, at <- positions(elem(tuple, i)) do
      fn tail -> put_elem(tuple, i, at.(tail)) end
    end
  end

  defp positions(_leaf), do: []

  defp within_list(list) do
    for {element, i} <- Enum.with_index(list), at <- positions(element) do
      fn tail -> List.replace_at(list, i, at.(tail)) end
    end
  end

  defp ended([last], tail), do: [last | tail]
  defp ended([head | rest], tail), do: [head | ended(rest, tail)]

  # Every call whose process died, each with its input and why.
  defp raised(inputs, call) do
    for input <- inputs,
        {pid, ref} = spawn_monitor(fn -> call.(input) end),
        reason = down(pid, ref),
        reason != :normal,
        do: {input, reason}
  end

  defp down(pid, ref) do
    receive do
      {:DOWN, ^ref, :process, ^pid, reason} -> reason
    end
  end

  # The value twin answers; where it answers faults, the twin raises ArgumentError naming them.
  defp answers(value, bang) do
    case value.() do
      {:ok, _value} = ok ->
        ok

      {:error, [_ | _]} ->
        error = assert_raise ArgumentError, bang
        assert error.message =~ "not a "
        error
    end
  end

  @tag verifies: "definition-untrusted"
  test "Schema.from_map/1: its pairs, a pair, values, status, an entry" do
    map =
      SchemaForm.to_map(
        Schema.new!(%{
          "state" => %{
            type: :category,
            order: ["ok", "bad"],
            status: %{"ok" => :good, "bad" => :bad},
            values: [%{value: "ok", name: "OK"}, %{value: "bad", name: "Bad"}]
          },
          "n" => %{type: :number, bounds: [0, 1]}
        })
      )

    assert length(improper(map)) >= 8

    assert raised(improper(map), fn pairs ->
             answers(fn -> SchemaForm.from_map(pairs) end, fn -> SchemaForm.from_map!(pairs) end)
           end) == []
  end

  @tag verifies: "definition-untrusted"
  test "Static.from_map/2 and from_json/2: a form's lists and the options' list" do
    schema = Schema.new!(%{"t" => %{type: :number, window: true}, "v" => %{type: :number}})

    delivery =
      Delivery.new!([%{"t" => 1, "v" => 2}],
        served: [window: [1, 2], params: %{"p" => [1]}],
        schema: Schema.version(schema)
      )

    description =
      Description.new!(schema: schema, params: %{"p" => %{type: :term, values: [[1], [2]]}})

    {:ok, form} = StaticForm.to_map(Static.capture!(delivery, description))

    assert raised(improper(form), fn form ->
             answers(fn -> StaticForm.from_map(form) end, fn -> StaticForm.from_map!(form) end)
           end) == []

    assert raised(improper(limits: [items: 10]), fn opts ->
             json = JSON.encode!(form)

             answers(fn -> StaticForm.from_json(json, opts) end, fn ->
               StaticForm.from_json!(json, opts)
             end)
           end) == []
  end

  # -- generated documents ------------------------------------------------------------------

  # A leaf of any kind, small: the shapes are the generators' work, not the values'.
  defp leaf do
    one_of([
      integer(),
      float(),
      boolean(),
      constant(nil),
      atom(:alphanumeric),
      string(:printable, max_length: 6),
      constant(~U[2026-01-01 00:00:00Z]),
      constant(~D[2026-01-01]),
      constant(:category),
      constant(make_ref())
    ])
  end

  # A list of the type a reader takes, with the wrong tail.
  defp improper_list do
    map({nonempty(list_of(leaf(), max_length: 2)), leaf()}, fn {list, tail} ->
      tail = if is_list(tail) or tail == nil, do: :tail, else: tail
      list |> Enum.reverse() |> Enum.reduce(tail, &[&1 | &2])
    end)
  end

  defp value do
    one_of([
      leaf(),
      list_of(leaf(), max_length: 3),
      improper_list(),
      map_of(leaf(), leaf(), max_length: 2)
    ])
  end

  # A map form's value: the terms a decoded document holds.
  defp document_value do
    doc_leaf =
      one_of([integer(), float(), boolean(), constant(nil), string(:printable, max_length: 6)])

    one_of([
      doc_leaf,
      list_of(doc_leaf, max_length: 3),
      map_of(string(:alphanumeric, max_length: 4), doc_leaf, max_length: 2)
    ])
  end

  # Structs of every kind a map test passes: one that enumerates, one that enumerates as
  # pairs, one with fields that read as a description's keys, and plain values.
  defp structs do
    [
      ~U[2026-01-01 00:00:00Z],
      ~D[2026-01-01],
      1..2,
      MapSet.new([{"type", "number"}]),
      %URI{path: "type"}
    ]
  end

  # The descriptions a key's struct sits beside: none, and each one whose cross-checks read
  # another key, so a struct reaches every check on every run.
  defp struct_companions do
    [
      %{},
      %{order: []},
      %{order: ["x"]},
      %{type: :category, values: ["x"]},
      %{type: :category, values: ["x"], order: ["x"]},
      %{type: :category, status: %{"x" => :good}, order: ["x"]}
    ]
  end

  @tag verifies: "definition-untrusted"
  property "Schema from_map/1 and from_json/2 answer any document as a schema or faults" do
    keys = Schema.attributes()

    check all(
            pairs <-
              list_of(
                one_of([
                  tuple({leaf(), value()}),
                  list_of(value(), max_length: 2),
                  map(
                    {string(:alphanumeric, min_length: 1, max_length: 4),
                     map_of(one_of([member_of(keys), leaf()]), value(), max_length: 3)},
                    fn {name, description} -> [name, description] end
                  ),
                  leaf()
                ]),
                max_length: 3
              ),
            json <-
              one_of([
                string(:printable, max_length: 20),
                member_of([
                  ~s({"$version": 1, "fields": []}),
                  ~s({"fields": {"a": 1}}),
                  ~s([["a", {"type": 3}]]),
                  "[1, {",
                  "null"
                ])
              ]),
            named <- string(:alphanumeric, min_length: 1, max_length: 4),
            struct <- member_of(structs())
          ) do
      # On every run, not when a pair happens to be a binary name then a struct.
      assert SchemaForm.from_map([[named, struct]]) ==
               {:error, [{[named], {:type, :description}}]}

      assert {:error, [_ | _] = in_values} =
               SchemaForm.from_map([[named, %{"type" => "category", "values" => [struct]}]])

      assert {[named, :values], {:type, :values}} in in_values

      for key <- keys, companion <- struct_companions() do
        description = Map.put(companion, key, struct)

        answers(fn -> SchemaForm.from_map([[named, description]]) end, fn ->
          SchemaForm.from_map!([[named, description]])
        end)
      end

      answers(fn -> SchemaForm.from_map(pairs) end, fn -> SchemaForm.from_map!(pairs) end)
      answers(fn -> SchemaForm.from_json(json) end, fn -> SchemaForm.from_json!(json) end)
    end
  end

  @tag verifies: "definition-untrusted"
  property "Derived from_map/2 and from_json/2 answer any document as a derived source or faults" do
    check all(
            document <-
              map_of(
                member_of(["$version", "id", "from", "schema", "elixir", "per", "input", "x"]),
                document_value(),
                max_length: 4
              )
          ) do
      answers(fn -> DerivedForm.from_map(document) end, fn -> DerivedForm.from_map!(document) end)

      json = JSON.encode!(document)
      answers(fn -> DerivedForm.from_json(json) end, fn -> DerivedForm.from_json!(json) end)
    end
  end

  @tag verifies: "definition-untrusted"
  property "Static from_map/2 and from_json/2 answer any document as a source or faults" do
    {:ok, rows} =
      StaticForm.to_map(Static.new!([%{"t" => 1, "v" => 2.5}, %{"t" => 2, "v" => nil}]))

    signal = Signal.new!(:sine, [:t, :v], tick: 20)
    {:ok, description} = Macaw.Data.Source.describe(signal, nil)

    {:ok, delivery} =
      Macaw.Data.Source.fetch(signal, description, Request.new!(now: ~U[2026-01-01 00:00:00Z]))

    {:ok, captured} = StaticForm.to_map(Static.capture!(delivery, description))

    paths = [
      ["captured"],
      ["delivery"],
      ["delivery", "columns"],
      ["delivery", "served"],
      ["delivery", "served", "window"],
      ["delivery", "served", "reduced_with"],
      ["delivery", "served", "resolution"],
      ["delivery", "origin"],
      ["delivery", "schema"],
      ["description"],
      ["description", "schema"],
      ["description", "params"],
      ["description", "supports"],
      ["description", "chunk_span"]
    ]

    tagged =
      map(
        tuple(
          {member_of(~w($time $naive $date $duration $point $rgb $color $nope $$x)),
           document_value()}
        ),
        fn {tag, payload} -> %{tag => payload} end
      )

    check all(
            base <- member_of([rows, captured]),
            path <- member_of(paths),
            replacement <- one_of([document_value(), tagged, list_of(tagged, max_length: 2)]),
            extra <- map_of(string(:alphanumeric, max_length: 3), document_value(), max_length: 2),
            json <-
              one_of([
                string(:printable, max_length: 20),
                member_of([
                  ~s({"$version": 1}),
                  ~s({"$version": 2, "captured": true}),
                  "[1, {",
                  "null"
                ])
              ])
          ) do
      map = put_in(base, path, replacement)
      answers(fn -> StaticForm.from_map(map) end, fn -> StaticForm.from_map!(map) end)

      merged = Map.merge(base, extra)
      answers(fn -> StaticForm.from_map(merged) end, fn -> StaticForm.from_map!(merged) end)

      written = JSON.encode!(map)
      answers(fn -> StaticForm.from_json(written) end, fn -> StaticForm.from_json!(written) end)
      answers(fn -> StaticForm.from_json(json) end, fn -> StaticForm.from_json!(json) end)
    end
  end
end
