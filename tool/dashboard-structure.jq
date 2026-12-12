# Run on the HA host. Retain only the structure and identifiers used for counts.
def structure:
  if type == "array" then map(structure | select(. != null and . != {}))
  elif type == "object" then
    with_entries(
      if (.key | IN("type","condition","action")) then
        select(.value | strings | test("^(custom:)?[a-z][a-z0-9_-]{0,70}$"))
      elif (.key | IN("views","sections","cards","card","header","footer","else",
          "features","strategy","badges","elements","chips","entities","rows","items",
          "conditions","visibility","visible","tap_action","hold_action","double_tap_action",
          "icon_tap_action","icon_hold_action","icon_double_tap_action"))
      then .value |= structure
      else empty end
    ) | with_entries(select(.value != null and .value != [] and .value != {}))
  else null end;
[.[] | .data.config? | objects | select(has("views") or has("strategy")) | structure]
