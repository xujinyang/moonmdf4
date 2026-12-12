///|
fn emit(json : Json) -> Unit {
  println(json.stringify())
}

///|
fn value(raw : @cc.Value) -> Json {
  match raw {
    Unsigned(number) =>
      Json::number(number.to_double(), repr=number.to_string())
    Signed(number) => Json::number(number.to_double(), repr=number.to_string())
    Real(number) =>
      if number.is_finite() {
        Json::number(number)
      } else {
        Json::string(number.to_string())
      }
    Text(text) => Json::string(text)
    Blob(bytes) => { "hex": @hex.encode(bytes) }
  }
}

///|
fn sample_json(sample : @mdf.Sample) -> Json {
  {
    "raw": value(sample.raw),
    "physical": value(sample.physical),
    "invalid": sample.invalid,
  }
}

///|
fn series_json(series : @mdf.Series) -> Json {
  {
    "name": series.channel.name,
    "unit": series.channel.unit,
    "dtype": series.channel.dtype,
    "width": series.channel.width,
    "cc": series.channel.rule.kind,
    "samples": series.samples.map(sample_json),
  }
}

///|
fn describe(meta : @mdf.Index) -> Json {
  let groups : Array[Json] = []
  for data in meta.data {
    for group in data.groups {
      let channels : Array[Json] = []
      for channel in group.channels {
        channels.push({
          "name": channel.name,
          "unit": channel.unit,
          "dtype": channel.dtype,
          "width": channel.width,
          "cc": channel.rule.kind,
          "formula": channel.rule.formula(),
        })
      }
      groups.push({
        "name": group.name,
        "cycles": group.cycles,
        "stride": group.stride,
        "record_id_bytes": data.id_size,
        "channels": channels,
      })
    }
  }
  {
    "version": meta.version,
    "groups": groups,
    "metadata_bytes": meta.metadata_bytes,
    "history": meta.history.length(),
    "events": meta.events.map(event => event.name),
    "attachments": meta.attachments.map(item => item.name),
  }
}

///|
async fn metadata(path : String) -> @mdf.Index {
  let length = @fs.file_size(path)
  let file = @fs.open(path, mode=ReadOnly)
  defer file.close()
  let cache : Map[Int64, Bytes] = Map([])
  let mut missing = 0L
  let mut need = 0
  let read : @mdf.Reader = (offset, size) => {
    if size == 0 {
      return b""
    }
    let page = offset - offset % 16384L
    let delta = (offset - page).to_int()
    if cache.get(page) is Some(bytes) && bytes.length() >= delta + size {
      return bytes[delta:delta + size].to_owned()
    }
    missing = page
    need = (length - page).min((delta + size).max(16384).to_int64()).to_int()
    raise @bin.Fault(page, "IO", "need page")
  }
  let mut fetched = 0
  for ;; {
    need = 0
    try {
      return @mdf.index(length, read)
    } catch {
      @bin.Fault(_, "IO", "need page") => {
        guard need > 0 && need <= 67108864 - fetched && cache.length() < 2048 else {
          raise @bin.Fault(missing, "IO", "metadata page budget")
        }
        cache[missing] = file.at(missing).read_exactly(need)
        fetched += need
      }
      err => raise err
    }
  }
}

///|
fn csv(raw : @cc.Value) -> String {
  let text = match raw {
    Text(text) => text
    Blob(bytes) => @hex.encode(bytes)
    _ => value(raw).stringify()
  }
  "\"" + text.replace_all(old="\"", new="\"\"") + "\""
}

///|
async fn decode(
  path : String,
  command : String,
  name : String,
  format : String,
) -> Unit {
  guard @fs.file_size(path) <= 134217728L else {
    raise @bin.Fault(0L, "IO", "whole-file CLI limit")
  }
  let bytes = @fs.read_binary(path)
  let read = @mdf.memory(bytes)
  let meta = @mdf.index(bytes.length().to_int64(), read)
  let series = meta.decode(read)
  if command == "validate" {
    emit({ "valid": true, "channels": series.length() })
    return
  }
  if command == "read-all" {
    emit({ "index": describe(meta), "series": series.map(series_json) })
    return
  }
  for item in series {
    if item.channel.name != name {
      continue
    }
    match format {
      "json" => emit(series_json(item))
      "csv" => {
        println("index,raw,physical,invalid")
        for index, sample in item.samples {
          println(
            "\{index},\{csv(sample.raw)},\{csv(sample.physical)},\{sample.invalid}",
          )
        }
      }
      _ => raise @bin.Fault(0L, "CLI", "expected json or csv")
    }
    return
  }
  raise @bin.Fault(64L, "HD", "unknown channel")
}

///|
async fn main {
  try {
    match @env.args()[1:] {
      ["inspect", path] => emit(describe(metadata(path)))
      ["dump-window", path, name, "--start", start, "--count", count] => {
        let plan = metadata(path).plan(
          name,
          start=@string.parse_int(start),
          count=@string.parse_int(count),
        )
        let file = @fs.open(path, mode=ReadOnly)
        defer file.close()
        let parts = []
        for request in plan.ranges() {
          parts.push(file.at(request.offset).read_exactly(request.length))
        }
        emit({ "samples": plan.decode(parts).map(sample_json) })
      }
      ["range-plan", path, name, "--start", start, "--count", count] => {
        let plan = metadata(path).plan(
          name,
          start=@string.parse_int(start),
          count=@string.parse_int(count),
        )
        let ranges : Array[Json] = []
        for part in plan.ranges() {
          ranges.push({
            "offset": value(Signed(part.offset)),
            "length": part.length,
          })
        }
        emit({ "ranges": ranges })
      }
      ["dump-channel", path, name] => decode(path, "dump-channel", name, "json")
      ["dump-channel", path, name, "--format", format] =>
        decode(path, "dump-channel", name, format)
      ["read-all", path] => decode(path, "read-all", "", "")
      ["validate", path] => decode(path, "validate", "", "")
      ["write-demo", path] => @fs.write_binary(path, demo(0, "dt"))
      ["write-demo", path, seed, mode] =>
        @fs.write_binary(path, demo(@string.parse_int(seed), mode))
      _ => {
        println(
          "mdf4-inspect inspect|validate FILE / dump-channel FILE NAME [--format json|csv] / range-plan|dump-window FILE NAME --start N --count M / write-demo OUT [SEED dt|dz|transpose]",
        )
        @env.exit(2)
      }
    }
  } catch {
    @bin.Fault(at, block, reason) => {
      emit({
        "error": "MdfError",
        "offset": value(Signed(at)),
        "block": block,
        "reason": reason,
      })
      @env.exit(1)
    }
    err => {
      emit({ "error": "IO or argument", "reason": err.to_string() })
      @env.exit(2)
    }
  }
}
