defmodule Macaw.Surface.Links do
  @moduledoc false
  # A surface's `links` (spec/03 §7): which differently named identity fields are the same
  # identity, each field mapped in one step to a canonical name, declared once where the
  # components meet. Built with the surface, judged against the sources' schemas by
  # validation, and read by the state when `selection` is written and handed to a cell.

  alias Macaw.Data.Source.Description
  alias Macaw.Layers.Names

  @doc false
  # The links as given: `{links, faults}`, a map of field to canonical name, every name a
  # string. A value that is no map is `{[:links], {:type, :map}}`; a key or a canonical
  # name that is no name `{[:links, key], {:type, :name}}`; a canonical name that is itself
  # a linked field, a chain, `{[:links, field], {:chain, canonical}}`.
  @spec new(term()) :: {%{String.t() => String.t()}, [Macaw.Layers.Fault.t()]}
  def new(%{} = links) when not is_struct(links) do
    {named, faults} =
      Enum.reduce(links, {%{}, []}, fn {field, canonical}, {named, faults} ->
        {f, c} = {Names.name(field), Names.name(canonical)}

        if name?(f) and name?(c),
          do: {Map.put(named, f, c), faults},
          else: {named, [{[:links, if(name?(f), do: f, else: field)], {:type, :name}} | faults]}
      end)

    chains =
      for {field, canonical} <- named,
          canonical != field and Map.has_key?(named, canonical),
          do: {[:links, field], {:chain, canonical}}

    {named, Enum.reverse(faults) ++ chains}
  end

  def new(_other), do: {%{}, [{[:links], {:type, :map}}]}

  defp name?(name), do: is_binary(name) and name != ""

  @doc false
  # The links judged against the schemas of the sources on the surface (spec/03 §7): each
  # linked field must be a declared identity field of one of them, `{:not_identity, field}`
  # at `[:links, field]`; and the fields of one canonical name, the canonical name itself
  # where it is an identity field, must be of one type, else `{:link_type, canonical}` at
  # each linked field of it.
  @spec faults(%{String.t() => String.t()}, [Description.t()]) :: [Macaw.Layers.Fault.t()]
  def faults(links, _descriptions) when links == %{}, do: []

  def faults(links, descriptions) do
    types = identity_types(descriptions)

    unknown =
      for {field, _canonical} <- links,
          not Map.has_key?(types, field),
          do: {[:links, field], {:not_identity, field}}

    mixed =
      links
      |> Enum.group_by(&elem(&1, 1), &elem(&1, 0))
      |> Enum.flat_map(fn {canonical, fields} ->
        kinds =
          [canonical | fields]
          |> Enum.flat_map(&Map.get(types, &1, []))
          |> Enum.uniq()

        if length(kinds) > 1,
          do:
            for(
              field <- fields,
              Map.has_key?(types, field),
              do: {[:links, field], {:link_type, canonical}}
            ),
          else: []
      end)

    unknown ++ mixed
  end

  # Each identity field of the sources by name, with every type the sources give it.
  defp identity_types(descriptions) do
    for %Description{schema: schema} <- descriptions,
        {field, %{identity: true, type: type}} <- schema.fields do
      {field, type}
    end
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {field, types} -> {field, Enum.uniq(types)} end)
  end

  @doc false
  # A field's canonical name: the one its link names, else its own.
  @spec canonical(%{String.t() => String.t()}, String.t()) :: String.t()
  def canonical(links, field), do: Map.get(links, field, field)
end
