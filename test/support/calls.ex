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
end
