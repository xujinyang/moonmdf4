///|
fn demo(seed : Int32, mode : String) -> Bytes raise @bin.MdfError {
  guard seed >= 0 && seed <= 10000 else {
    raise @bin.Fault(0L, "CLI", "seed outside 0..10000")
  }
  let storage : @writer.Storage = match mode {
    "dt" => Plain
    "dz" => Zlib
    "transpose" => Transposed
    _ => raise @bin.Fault(0L, "CLI", "storage must be dt, dz or transpose")
  }
  let groups : Array[@writer.Group] = []
  for group in 0..<2 {
    let rows = 17 + seed % 31 + group * 3
    let columns : Array[@writer.Column] = []
    for index in 0..<5 {
      let width = [8, 16, 32, 64, if group == 0 { 32 } else { 64 }][index]
      let dtype = (if index == 4 { 4 } else { group * 2 }) +
        (seed + index + group) % 2
      let values : Array[@cc.Value] = Array::makei(rows, row => {
        let value = (row * 7 + seed * 3 + index) % 101
        if index == 4 {
          Real(value.to_double() / 8.0 - 4.0)
        } else if group == 0 {
          Unsigned(value.to_uint64())
        } else {
          Signed((value - 50).to_int64())
        }
      })
      let scale : @writer.Scale = match index {
        1 => Linear(0.25, -2.0)
        2 => Table([-60.0, 1.0, 0.0, 3.0, 100.0, 13.0], seed % 2 == 0)
        _ => Identity
      }
      columns.push({
        name: "sensor_\{group}_\{index}",
        unit: "V",
        width,
        dtype,
        values,
        scale,
      })
    }
    groups.push({
      name: "rack_\{group}",
      timestamps: Array::makei(rows, row => row.to_double() / 128.0),
      columns,
    })
  }
  @writer.write(groups, storage~)
}
