defmodule Macaw.RequestReads do
  @moduledoc """
  The parameters a slot's request reads (spec/03 §1.5, #441): a component's optional
  answer, a behavior of macaw's as `Macaw.Container` is.

  A slot's request reads its cell's settings only through the component's `order/2` and
  `budget/3`. A component that names the parameters they read, `request_reads(slot)`,
  says that a change of any other setting changes its markup and never its request, so
  `Macaw.State.affected/2` renders the cell and fetches nothing for it. A component that
  doesn't answer reads every setting, as any component's request may.
  """

  @doc "The parameters `slot`'s request reads: those its `order/2` and `budget/3` read."
  @callback request_reads(slot :: String.t()) :: [String.t()]

  @doc """
  Whether `module`'s `slot` request reads the parameter `param`: as its
  `request_reads/1` answers, else `true`.

      iex> Macaw.RequestReads.reads?(Macaw.Builtin.Table, "rows", "sort")
      true
      iex> Macaw.RequestReads.reads?(Macaw.Builtin.Table, "rows", "caption")
      false
      iex> Macaw.RequestReads.reads?(Macaw.Builtin.Feed, "rows", "label")
      true
  """
  @spec reads?(module(), String.t(), String.t()) :: boolean()
  def reads?(module, slot, param) when is_atom(module) and is_binary(slot) and is_binary(param) do
    Code.ensure_loaded(module)

    if function_exported?(module, :request_reads, 1),
      do: param in module.request_reads(slot),
      else: true
  end
end
