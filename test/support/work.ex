defmodule Macaw.Test.Work do
  @moduledoc """
  The work a function does, counted rather than timed (spec/00 §4.1's cost claims): the
  reductions a run spends with no garbage collection in them, and the heap words it
  allocates. Ported from macaw_data's `Macaw.Data.Test.Work` (macaw_data#66, #703), whose
  test support its Hex package doesn't ship; macaw calls no native code, so its dirty
  scheduler scope is left out.

  **The count is the run's execution, with no collection in it.** A collection is charged
  to the process that pays for it, and how many a run takes depends on the heap its
  process brings to it. So the function runs twice, each time in a process of its own: the
  first run loads any module it calls first and measures the words it allocates, read from
  the collections traced in it; the second is spawned with a minimum heap of those words
  and a margin, and a binary heap no run reaches, so it collects nothing. A collection in
  the counted run is an error that says so, rather than a count with it in.

  The trace goes to a process held suspended, so no tracer's wake-up is charged to the
  counted one. A guard that wants a count exact runs where no other test loads or purges
  code: not async.

  The function must do its work in the process it runs in, and must not depend on the
  caller's process: its dictionary, its mailbox or `self()`.
  """

  # The counted heap's margin over what the first run allocated, and its floor in words.
  @margin 4
  @floor 100_000

  # A binary heap no run reaches, so binaries trigger no collection (words).
  @bin_vheap 1_000_000_000

  @doc """
  The reductions one run of `fun` spends, its collections excluded, and its result.

      iex> {work, 6} = Macaw.Test.Work.reductions(fn -> Enum.sum([1, 2, 3]) end)
      iex> work > 0
      true
  """
  @spec reductions((-> result)) :: {pos_integer(), result} when result: term()
  def reductions(fun) when is_function(fun, 0) do
    %{words: words} = run(fun, [])
    heap = words + div(words, @margin) + @floor

    case run(fun, min_heap_size: heap, min_bin_vheap_size: @bin_vheap) do
      %{collections: 0, work: work, result: result} ->
        {work, result}

      %{collections: n} ->
        raise "the counted run collected #{n} times in a heap of #{heap} words, sized " <>
                "for the #{words} its first run allocated: the function does not " <>
                "allocate the same on every run (Macaw.Test.Work)"
    end
  end

  @doc """
  The heap words one run of `fun` allocates, and its result: exact, read from the
  collections the run is held between. The run's process collects once just before `fun`
  and once just after it, so the words it allocated are the young heap the last
  collection starts with, less what the first one left, and across any collection
  between, the same of each. A binary over 64 bytes is off the heap and costs only its
  few words of reference.

      iex> {words, _} = Macaw.Test.Work.words(fn -> Enum.to_list(1..1000) end)
      iex> words >= 2000
      true
  """
  @spec words((-> result)) :: {non_neg_integer(), result} when result: term()
  def words(fun) when is_function(fun, 0) do
    held = fn ->
      :erlang.garbage_collect()
      result = fun.()
      :erlang.garbage_collect()
      result
    end

    %{traces: traces, result: result} = run(held, [])
    {allocated(traces, nil, 0), result}
  end

  # The words allocated between the first collection's end and the last one's start: at
  # each start, the young heap and its fragments, less what the collection before left.
  defp allocated([], _left, words), do: words

  defp allocated([{:trace, _pid, finish, info} | rest], _left, words)
       when finish in [:gc_minor_end, :gc_major_end],
       do: allocated(rest, info[:heap_size], words)

  defp allocated([{:trace, _pid, start, info} | rest], left, words)
       when start in [:gc_minor_start, :gc_major_start] and is_integer(left),
       do: allocated(rest, nil, words + info[:heap_size] + info[:mbuf_size] - left)

  defp allocated([_trace | rest], left, words), do: allocated(rest, left, words)

  # `fun` run in a process spawned for it alone, with `options`, its collections traced to
  # a collector held suspended: the reductions it spent, its result, how many times it
  # collected and how many words it allocated. Every wait is on a message, with no
  # `after`: the test's own timeout bounds a run that never ends.
  defp run(fun, options) do
    parent = self()
    callers = [parent | Process.get(:"$callers", [])]
    tag = make_ref()

    {pid, monitor} =
      :erlang.spawn_opt(
        fn ->
          Process.put(:"$callers", callers)
          receive do: (^tag -> :ok)
          {:reductions, before} = Process.info(self(), :reductions)
          result = fun.()
          {:reductions, after_} = Process.info(self(), :reductions)
          {:heap_size, heap} = Process.info(self(), :heap_size)
          send(parent, {tag, after_ - before, heap, result})
        end,
        [:monitor | options]
      )

    collector = collector()
    :erlang.trace(pid, true, [:garbage_collection, {:tracer, collector}])
    send(pid, tag)

    receive do
      {^tag, work, heap, result} ->
        receive do: ({:DOWN, ^monitor, :process, ^pid, _reason} -> :ok)
        delivered = :erlang.trace_delivered(pid)
        receive do: ({:trace_delivered, ^pid, ^delivered} -> :ok)
        traces = collected(collector)
        {collections, words} = traced(pid, heap, traces)
        %{work: work, result: result, collections: collections, words: words, traces: traces}

      {:DOWN, ^monitor, :process, ^pid, reason} ->
        collected(collector)
        crashed(reason)
    end
  end

  # The process the counted run's trace goes to, suspended, so a trace message only joins
  # its queue and wakes no tracer. Linked, so it ends with the caller whatever happens.
  defp collector do
    collector = spawn_link(fn -> receive do: (:never_sent -> :ok) end)
    true = :erlang.suspend_process(collector)
    collector
  end

  defp collected(collector) do
    {:messages, traces} = Process.info(collector, :messages)
    Process.unlink(collector)
    Process.exit(collector, :kill)
    traces
  end

  # How many collections were traced from `pid`, and the words it allocated: each
  # collection's young heap at its start, less what the one before it left, and what the
  # last one left against the heap at the end.
  defp traced(pid, heap, traces) do
    {left, words, n} = Enum.reduce(traces, {0, 0, 0}, &trace(pid, &1, &2))
    {n, words + heap - left}
  end

  defp trace(pid, {:trace, pid, start, info}, {left, words, n})
       when start in [:gc_minor_start, :gc_major_start],
       do: {left, words + info[:heap_size] + info[:mbuf_size] - left, n + 1}

  defp trace(pid, {:trace, pid, finish, info}, {_left, words, n})
       when finish in [:gc_minor_end, :gc_major_end],
       do: {info[:heap_size], words, n}

  defp crashed({exception, stacktrace}) when is_exception(exception),
    do: reraise(exception, stacktrace)

  defp crashed(reason), do: exit(reason)
end
