defmodule Macaw.Template.Whole do
  @moduledoc false
  # The stacked result validated whole (spec/06 §2.6): exactly one main, a landmark per
  # role with navs and regions labeled, DOM order equal to visual order. Each fault is
  # `{path, reason, blame}`, `blame` the paths whose highest setter is at fault.

  alias Macaw.Layout.Areas

  @once [:banner, :contentinfo]
  @labeled [:navigation, :region]

  def faults(regions, order, layout) do
    in_order = for name <- order, Map.has_key?(regions, name), do: regions[name]
    mains(in_order) ++ landmarks(in_order) ++ labels(in_order) ++ visual(regions, order, layout)
  end

  defp mains(regions) do
    case Enum.filter(regions, &(&1.role == :main)) do
      [] ->
        [{[:regions], :no_main, [[:regions]]}]

      [first | rest] ->
        for(r <- rest, do: role_fault(r, {:duplicate_landmark, :main, first.name})) ++
          for r <- [first | rest],
              r.hidden,
              do: {[:regions, r.name, :hidden], :hidden_main, [[:regions, r.name, :hidden]]}
    end
  end

  defp landmarks(regions) do
    for role <- @once,
        [first | rest] <- [Enum.filter(regions, &(&1.role == role))],
        r <- rest,
        do: role_fault(r, {:duplicate_landmark, role, first.name})
  end

  defp role_fault(region, reason),
    do: {[:regions, region.name, :role], reason, [[:regions, region.name, :role]]}

  defp labels(regions) do
    required =
      for r <- regions,
          r.role in @labeled,
          r.label == nil,
          do:
            {[:regions, r.name, :label], {:label_required, r.role},
             [[:regions, r.name, :label], [:regions, r.name, :role]]}

    duplicates =
      for {{role, _label}, [first | rest]} <-
            Enum.group_by(regions, &{&1.role, &1.label}),
          role not in [:main | @once],
          not (role in @labeled and first.label == nil),
          r <- rest,
          do:
            {[:regions, r.name, :label], {:duplicate_label, role, first.name},
             [[:regions, r.name, :label], [:regions, r.name, :role]]}

    required ++ duplicates
  end

  defp visual(_regions, _order, :stack), do: []

  defp visual(regions, order, {:areas, %{template: template} = options}) do
    names = Map.keys(regions)
    areas = template |> List.flatten() |> Enum.reject(&is_nil/1) |> Enum.uniq()
    at = [:layout, :options, :template]

    unknown =
      for area <- areas,
          area not in names,
          do: {at, {:unknown_region, area}, [[:layout], [:regions, area]]}

    no_area =
      for name <- Enum.sort(names),
          name not in areas,
          do: {[:regions, name], {:no_area, name}, [[:regions, name], [:layout]]}

    cells = for name <- names, name in areas, into: %{}, do: {name, %{place: %{area: name}}}
    visual = Areas.order(cells, options)
    dom = Enum.filter(order, &Map.has_key?(cells, &1))

    order_fault =
      if unknown == [] and no_area == [] and dom != visual,
        do: [{[:order], {:visual_order, visual}, [[:order], [:layout]]}],
        else: []

    unknown ++ no_area ++ order_fault
  end
end
