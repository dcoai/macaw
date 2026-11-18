defmodule Macaw.RequestReadsTest do
  # A setting a component's requests don't read renders its cell without a fetch (spec/03
  # §1.5, #441).
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Macaw.{Registry, RequestReads, State, Surface}
  alias Macaw.Data.Schema
  alias Macaw.Test.{Contexts, Rows}

  @registry Registry.new!([Macaw.Builtin, Macaw.Test.StatePackage])

  defp validated(cells) do
    schema = Schema.new!(%{"v" => %{type: :number}, "host" => %{type: :category}})

    state = %{
      "limit" => %{type: :number, initial: 5},
      "page" => %{type: :number},
      "by" => %{type: :text}
    }

    {:ok, surface} =
      Surface.new(name: "s", state: state, cells: cells, layout: {:stack, order: Map.keys(cells)})

    {:ok, validated} =
      Surface.validate(surface, @registry, %{"plain" => {%Rows{schema: schema}, nil}})

    validated
  end

  @tag verifies: "state-request-reads"
  test "a setting its request doesn't read renders the cell; one it reads fetches" do
    v =
      validated(%{
        "p" => %{
          component: "test.pager",
          source: "plain",
          settings: %{"limit" => {:state, "limit"}, "page" => {:state, "page"}}
        },
        "t" => %{component: "macaw.table", source: "plain", settings: %{"sort" => {:state, "by"}}}
      })

    {:ok, state} = State.new(v)

    assert State.affected(state, ["page"]) == %{fetch: [], render: ["p"]}
    assert State.affected(state, ["limit"]) == %{fetch: [{"p", "rows"}], render: ["p"]}
    assert State.affected(state, ["by"]) == %{fetch: [{"t", "rows"}], render: ["t"]}
  end

  @tag verifies: "state-request-reads"
  test "a component that names nothing reads every setting; the table names its sort" do
    assert RequestReads.reads?(Macaw.Builtin.Table, "rows", "sort")
    assert RequestReads.reads?(Macaw.Builtin.Table, "rows", "order")
    refute RequestReads.reads?(Macaw.Builtin.Table, "rows", "caption")
    refute RequestReads.reads?(Macaw.Test.Pager, "rows", "page")
    assert RequestReads.reads?(Macaw.Builtin.Feed, "rows", "limit")
    assert RequestReads.reads?(Macaw.Test.Dial, "rows", "anything")
  end

  # The table's settings: every parameter it has, at generated values.
  defp settings do
    fixed_map(%{
      "caption" => string(:printable, max_length: 5),
      "identity" => member_of(["", "host", "v"]),
      "sort" => member_of(["", "host", "v"]),
      "order" => member_of(["asc", "desc"])
    })
  end

  @tag verifies: "state-request-reads"
  property "the table's order and budget read only the parameters it names" do
    reads = Macaw.Builtin.Table.request_reads("rows")

    check all(
            a <- settings(),
            b <- settings(),
            h <- integer(0..5_000)
          ) do
      # `b` with every parameter the request reads taken from `a`.
      b = Map.merge(b, Map.take(a, reads))
      context = Contexts.at({600, h})

      assert Macaw.Builtin.Table.order("rows", a) == Macaw.Builtin.Table.order("rows", b)

      assert Macaw.Component.budget(Macaw.Builtin.Table, "rows", a, context) ==
               Macaw.Component.budget(Macaw.Builtin.Table, "rows", b, context)
    end
  end
end
