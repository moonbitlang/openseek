// Shared bounded catalog representation for both live discovery and persisted
// cache entries. `mcp.McpTool` is read-only outside `mcp`, so projecting both
// sources into this internal shape keeps `mcp`'s public API unchanged and
// applies the exact same size/shape bounds everywhere.

///|
priv struct CatalogTool {
  name : String
  description : String
  input_schema : Json
  output_schema : Json?
}

///|
priv struct CatalogSnapshot {
  instructions : String?
  tools : Array[CatalogTool]
}

///|
fn project_instructions(instructions : String?) -> String? {
  guard instructions is Some(text) && !text.is_blank() else { return None }
  Some(cut(text.trim().to_owned(), MaxServerTextChars))
}

///|
fn project_tool_fields(
  name~ : String,
  description~ : String,
  input_schema~ : Json,
  output_schema~ : Json?,
) -> CatalogTool {
  let bounded_input : Json = if input_schema is Object(_) &&
    input_schema.stringify().length() <= MaxSchemaChars {
    input_schema
  } else {
    { "type": "object" }
  }
  let bounded_output = match output_schema {
    Some(Object(_) as output) if output.stringify().length() <= MaxSchemaChars =>
      Some(output)
    _ => None
  }
  {
    name,
    description: cut(description, MaxDescriptionChars),
    input_schema: bounded_input,
    output_schema: bounded_output,
  }
}

///|
fn project_snapshot(
  instructions : String?,
  tools : Array[@mcp.McpTool],
) -> CatalogSnapshot {
  {
    instructions: project_instructions(instructions),
    tools: tools.map(tool => {
      project_tool_fields(
        name=tool.name,
        description=tool.description,
        input_schema=tool.input_schema,
        output_schema=tool.output_schema,
      )
    }),
  }
}

///|
fn push_catalog_error(
  items : Array[Json],
  server : String,
  error : String,
) -> Unit {
  items.push({
    "server": Json(server),
    "error": Json(cut(error, MaxServerTextChars)),
  })
}

///|
fn push_catalog_snapshot(
  items : Array[Json],
  server : String,
  snapshot : CatalogSnapshot,
) -> Unit {
  let fields : Map[String, Json] = { "server": Json(server) }
  if snapshot.instructions is Some(instructions) {
    fields["instructions"] = Json(instructions)
  }
  items.push(Json::object(fields))
  for tool in snapshot.tools {
    let record : Map[String, Json] = {
      "name": Json(tool.name),
      "description": Json(tool.description),
      "input_schema": tool.input_schema,
    }
    if tool.output_schema is Some(output) {
      record["output_schema"] = output
    }
    items.push({ "server": Json(server), "tool": Json::object(record) })
  }
}
