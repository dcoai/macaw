defmodule Macaw.Page.Exports do
  @moduledoc false
  # Each mirror on a page resolved against the export it reads (spec/03 §5.2): the surface
  # on the page, the name one it exports, never an internal, and the export's state of the
  # mirror's type and values. A surface that failed its own validation is judged by its own
  # faults, never here.

  alias Macaw.Layers.Fault

  @doc false
  # The export a mirror reads, `{:ok, surface, state}` of the validated exporter, or
  # `{:error, reason}`; `:unjudged` for a surface on the page that failed its own pass.
  @spec resolve(
          %{String.t() => Macaw.Surface.Validated.t()},
          [String.t()],
          String.t(),
          String.t()
        ) ::
          {:ok, Macaw.Surface.Validated.t(), String.t()} | {:error, term()} | :unjudged
  def resolve(by_name, on_page, surface, name) do
    case Map.fetch(by_name, surface) do
      {:ok, v} ->
        case Map.fetch(v.exports, name) do
          {:ok, state} -> {:ok, v, state}
          :error -> {:error, internal(v, surface, name)}
        end

      :error ->
        if surface in on_page, do: :unjudged, else: {:error, {:unknown_surface, surface}}
    end
  end

  defp internal(v, surface, name) do
    if Map.has_key?(v.state, name) or name in Macaw.State.standard(),
      do: {:not_exported, surface, name},
      else: {:unknown_export, surface, name}
  end

  @doc false
  # Every mirror's fault on the page, by path from the page.
  @spec faults([{String.t(), non_neg_integer(), Macaw.Surface.Validated.t()}], [String.t()]) ::
          [Fault.t()]
  def faults(indexed, on_page) do
    by_name = Map.new(indexed, fn {_region, _i, v} -> {v.surface.name, v} end)

    for {region, i, v} <- indexed,
        {name, %{from: {:export, surface, export}} = mirror} <- Enum.sort(v.state),
        reason <- judged(resolve(by_name, on_page, surface, export), mirror, surface, export),
        do: {[:regions, region, i, :state, name, :from], reason}
  end

  defp judged(:unjudged, _mirror, _surface, _export), do: []
  defp judged({:error, reason}, _mirror, _surface, _export), do: [reason]

  defp judged({:ok, v, state}, mirror, surface, export) do
    case Map.fetch(v.state, state) do
      {:ok, source} -> agree(source, mirror, surface, export)
      # A standard state: `selection` is a scalar or a map of fields, read by a mirror of
      # any type and judged where it lands; `window` has no state source's type.
      :error when state == "selection" -> []
      :error -> [{:export_type, surface, export, :window, mirror.type}]
    end
  end

  defp agree(source, mirror, surface, export) do
    cond do
      source.type != mirror.type ->
        [{:export_type, surface, export, source.type, mirror.type}]

      mirror.values == nil ->
        []

      source.values != nil and Enum.all?(source.values, &(&1 in mirror.values)) ->
        []

      true ->
        [{:export_values, surface, export}]
    end
  end
end
