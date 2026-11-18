defmodule Macaw.SurfaceBuildCostTest do
  # Building a surface costs work linear in its cells (spec/06 §3.2): a list's names, order
  # and faults gathered in one pass, and no regex compiled per cell. Not async: a count of
  # reductions, and of calls to `:re.compile`, wants no other test running code.
  use ExUnit.Case
  use ExUnitProperties

  alias Macaw.Layers.{Fault, Names}
  alias Macaw.Surface
  alias Macaw.Surface.Cell

  defp note(text), do: %{component: "test.note", settings: %{"text" => text}}

  # The least of several counts of one call's reductions, each in a process of its own whose
  # heap already holds what the call allocates, so no collection is counted.
  defp reductions(fun) do
    for _run <- 1..5 do
      parent = self()

      {pid, monitor} =
        :erlang.spawn_opt(
          fn ->
            {:reductions, before} = Process.info(self(), :reductions)
            result = fun.()
            {:reductions, after_} = Process.info(self(), :reductions)
            send(parent, {self(), after_ - before, result})
          end,
          [:monitor, min_heap_size: 2_000_000]
        )

      receive do
        {^pid, work, _result} ->
          receive do: ({:DOWN, ^monitor, :process, ^pid, _reason} -> :ok)
          work
      end
    end
    |> Enum.min()
  end

  # The calls to `:re.compile/1,2` this process makes while `fun` runs: a trace session of
  # its own traces this process alone, and a counter, its tracer, counts the call messages
  # once every one is delivered.
  defp regex_compiles(fun) do
    me = self()
    counter = spawn_link(fn -> count_compiles(me, 0) end)
    session = :trace.session_create(:surface_build_cost, counter, [])
    # A pattern covers loaded modules only.
    Code.ensure_loaded!(:re)
    2 = :trace.function(session, {:re, :compile, :_}, true, [:local])
    :trace.process(session, me, true, [:call])
    fun.()
    :trace.process(session, me, false, [:call])
    ref = :trace.delivered(session, me)
    receive do: ({:trace_delivered, ^me, ^ref} -> :ok)
    send(counter, {:count, me})
    count = receive do: ({:compiles, n} -> n)
    true = :trace.session_destroy(session)
    count
  end

  defp count_compiles(me, n) do
    receive do
      {:trace, ^me, :call, {:re, :compile, _args}} -> count_compiles(me, n + 1)
      {:count, ^me} -> send(me, {:compiles, n})
    end
  end

  # The one-at-a-time derivation spec/06 §3.2 states: each listed cell named by its own name
  # or `<word>_<source>`, numbered past every name taken, the explicit names first, then the
  # names given before it in list order; its faults at `[:cells, i | path]`.
  defp model(cells) do
    explicit =
      for %{} = c <- cells, not is_struct(c), Map.get(c, :name) != nil, do: Names.name(c.name)

    {order, faults} =
      cells
      |> Enum.with_index()
      |> Enum.reduce({[], []}, fn {c, i}, {order, faults} ->
        case model_name(c, explicit ++ order) do
          {:ok, name} ->
            if name in order,
              do: {order, faults ++ [{[:cells, i, :name], {:duplicate, name}}]},
              else: {order ++ [name], faults}

          {:error, path, reason} ->
            {order, faults ++ [{[:cells, i | path], reason}]}
        end
      end)

    {order, Fault.sort(faults)}
  end

  defp model_name(%{name: given}, _taken) when given != nil do
    spelled = Names.name(given)

    if is_binary(spelled) and spelled =~ ~r/\A[a-z][a-z0-9_]*\z/,
      do: {:ok, spelled},
      else: {:error, [:name], {:type, :name}}
  end

  defp model_name(%{component: component} = c, taken) do
    word = component |> String.split(".") |> List.last()
    base = if c[:source], do: "#{word}_#{c.source}", else: word
    candidates = [base | for(n <- 2..(length(taken) + 2), do: "#{base}_#{n}")]
    {:ok, Enum.find(candidates, &(&1 not in taken))}
  end

  defp model_name(%{}, _taken), do: {:error, [:component], :required}
  defp model_name(_other, _taken), do: {:error, [], {:type, :map}}

  defp listed_cell do
    one_of([
      fixed_map(%{
        component: member_of(["test.note", "test.series", "macaw.table"]),
        source: member_of([nil, "services", "lat"])
      }),
      fixed_map(%{
        component: member_of(["test.note", "macaw.table"]),
        name: member_of(["note", "note_2", "note_3", "table_services", :note_2, "a", "Bad", 7])
      }),
      constant(%{settings: %{}}),
      constant(7)
    ])
    |> map(fn
      %{source: nil} = c -> Map.delete(c, :source)
      c -> c
    end)
  end

  @tag verifies: "surface-build-cost"
  property "a listed surface's names, order and faults are the one-at-a-time derivation's" do
    check all(cells <- list_of(listed_cell(), min_length: 1, max_length: 12)) do
      {order, faults} = model(cells)

      case Surface.new(name: "ops", cells: cells) do
        {:ok, surface} ->
          assert faults == []
          assert surface.layout == {"stack", %{order: order}}
          assert surface.cells |> Map.keys() |> Enum.sort() == Enum.sort(order)

        {:error, all} ->
          listed = for {[:cells, i | _], _} = f <- all, is_integer(i), do: f
          assert listed == faults
      end
    end
  end

  @tag verifies: "surface-build-cost"
  test "building a listed surface costs reductions linear in its cells" do
    build = fn n ->
      cells = for i <- 1..n, do: note("#{i}")
      reductions(fn -> {:ok, _surface} = Surface.new(name: "ops", cells: cells) end)
    end

    few = build.(100)
    many = build.(400)

    assert many <= few * 4.6, "400 cells cost #{many} reductions, 100 cost #{few}"
    # Measured 2026-11-18: 113,213 reductions on 400 cells (1,540,253 before #383); the
    # bound is about twice it.
    assert many <= 230_000, "400 cells cost #{many} reductions"
  end

  @tag verifies: "surface-build-cost"
  property "whether a name is numbered agrees with its pattern, compiling no regex" do
    check all(
            word <- member_of(["note", "table", "series_x"]),
            source <- member_of([nil, "services", "lat"]),
            suffix <-
              one_of([
                constant(""),
                constant("_"),
                map(integer(0..100_000), &"_#{&1}"),
                map(string(:ascii, max_length: 4), &"_#{&1}"),
                constant("_٣"),
                constant("_2a"),
                constant("2")
              ]),
            other? <- boolean()
          ) do
      attrs = if source, do: %{component: "x.#{word}", source: source}, else: %{component: word}
      {:ok, cell} = Cell.new(attrs, nil)
      base = if source, do: "#{word}_#{source}", else: word
      name = if other?, do: "other" <> suffix, else: base <> suffix

      assert Surface.numbered?(name, cell) == (name =~ ~r/\A#{Regex.escape(base)}_[0-9]+\z/)
    end

    {:ok, surface} =
      Surface.new(name: "ops", cells: for(i <- 1..50, do: note("#{i}")))

    compiles =
      regex_compiles(fn ->
        for {name, cell} <- surface.cells, do: Surface.numbered?(name, cell)
      end)

    assert compiles == 0, "judging 50 names compiled #{compiles} regexes"
  end
end
