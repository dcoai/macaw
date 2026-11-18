defmodule Macaw.Test.KeyedPlacement do
  @moduledoc """
  The table's keyed parts (`Macaw.Builtin.Table.Rows`, #434) placed as a runtime that
  renders rows by key places them: its head and tail as they are, its rows as a LiveView
  keyed comprehension, one entry per row under the row's key, and a live range's gaps
  (#440) as parts of their own. `render/2` renders one
  placement and diffs it against the last, as LiveView does on an update, and answers the
  diff and the fingerprints the next update diffs against.

  macaw has no runtime LiveView dependency (`phoenix_live_view` is test-only), so this is
  the test's stand-in for macaw_live's placement, which proves what the keyed parts allow:
  a change sends only the rows whose markup changed.
  """

  use Phoenix.Component

  alias Macaw.Builtin.Table.Rows
  alias Phoenix.LiveView.Diff

  @doc "The keyed parts placed: the head, each row by its key, the tail."
  def table(assigns) do
    ~H"""
    {Phoenix.HTML.raw(@head)}{Phoenix.HTML.raw(@gap_before)}<.row :for={{key, _, markup} <- @rows} :key={key} markup={markup} />{Phoenix.HTML.raw(@gap_after)}{Phoenix.HTML.raw(@tail)}
    """
  end

  defp row(assigns), do: ~H"{Phoenix.HTML.raw(@markup)}"

  @doc """
  The diff `rows` costs: its first render with `nil`, else an update over the last
  placement `{previous, prints}`, the assigns that changed marked so. Answers `{diff,
  {rows, prints}}`.
  """
  def render(%Rows{} = rows, previous) do
    assigns = %{
      head: rows.head,
      gap_before: rows.gap_before,
      rows: rows.rows,
      gap_after: rows.gap_after,
      tail: rows.tail
    }

    {changed, prints} =
      case previous do
        nil ->
          {nil, Diff.new_fingerprints()}

        {%Rows{} = old, prints} ->
          was = %{
            head: old.head,
            gap_before: old.gap_before,
            rows: old.rows,
            gap_after: old.gap_after,
            tail: old.tail
          }

          {for({k, v} <- assigns, was[k] != v, into: %{}, do: {k, true}), prints}
      end

    {diff, prints, _components} =
      Diff.render(
        %Phoenix.LiveView.Socket{},
        table(Map.put(assigns, :__changed__, changed)),
        prints,
        Diff.new_components()
      )

    {diff, {rows, prints}}
  end

  @doc "Every binary a diff carries: the markup it sends."
  def sent(diff) when is_map(diff), do: diff |> Map.values() |> Enum.flat_map(&sent/1)
  def sent(list) when is_list(list), do: Enum.flat_map(list, &sent/1)
  def sent(binary) when is_binary(binary), do: [binary]
  def sent(_other), do: []
end
