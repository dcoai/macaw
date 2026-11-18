defmodule Macaw.Test.Calls do
  @moduledoc false
  # How many times this process calls a function while `fun` runs, local calls included: a
  # trace session of its own traces this process alone, and a counter, its tracer, counts
  # the call messages once every one is delivered. So a test can say "judged once" or
  # "built no registry" by counting, never by timing, and other processes running at once
  # count nothing.

  @spec count({module(), atom(), arity() | :_}, (-> result)) :: {result, non_neg_integer()}
        when result: term()
  def count({module, function, arity}, fun) do
    me = self()
    counter = spawn_link(fn -> counted(me, module, function, 0) end)
    session = :trace.session_create(:macaw_test_calls, counter, [])
    # A pattern covers loaded modules only, and one that matches nothing would count 0.
    Code.ensure_loaded!(module)
    matched = :trace.function(session, {module, function, arity}, true, [:local])
    true = matched > 0
    :trace.process(session, me, true, [:call])
    result = fun.()
    :trace.process(session, me, false, [:call])
    ref = :trace.delivered(session, me)
    receive do: ({:trace_delivered, ^me, ^ref} -> :ok)
    send(counter, {:count, me})
    count = receive do: ({:calls, n} -> n)
    true = :trace.session_destroy(session)
    {result, count}
  end

  defp counted(me, module, function, n) do
    receive do
      {:trace, ^me, :call, {^module, ^function, _args}} -> counted(me, module, function, n + 1)
      {:count, ^me} -> send(me, {:calls, n})
    end
  end

  # What a function answered while `fun` runs, in this process and every process it
  # spawns, as a fetch's tasks are: a trace session of its own, the returns in the order
  # each process gave them, once every trace message is delivered.
  @spec returns({module(), atom(), arity() | :_}, (-> result)) :: {result, [term()]}
        when result: term()
  def returns({module, function, arity}, fun) do
    me = self()
    collector = spawn_link(fn -> returned(me, module, function, []) end)
    session = :trace.session_create(:macaw_test_returns, collector, [])
    Code.ensure_loaded!(module)

    matched =
      :trace.function(session, {module, function, arity}, [{:_, [], [{:return_trace}]}], [:local])

    true = matched > 0
    :trace.process(session, me, true, [:call, :set_on_spawn])
    result = fun.()
    :trace.process(session, me, false, [:call, :set_on_spawn])
    ref = :trace.delivered(session, :all)
    receive do: ({:trace_delivered, :all, ^ref} -> :ok)
    send(collector, {:returns, me})
    values = receive do: ({:returned, values} -> values)
    true = :trace.session_destroy(session)
    {result, values}
  end

  defp returned(me, module, function, values) do
    receive do
      {:trace, _pid, :call, {^module, ^function, _args}} ->
        returned(me, module, function, values)

      {:trace, _pid, :return_from, {^module, ^function, _arity}, value} ->
        returned(me, module, function, [value | values])

      {:returns, ^me} ->
        send(me, {:returned, Enum.reverse(values)})
    end
  end
end
