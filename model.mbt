///|
pub type Reader = (Int64, Int32) -> Bytes raise @bin.MdfError

///|
pub(all) struct Limits {
  blocks : Int32
  hops : Int32
  channels : Int32
  records : Int32
  metadata : Int32
  output : Int32
  samples : Int32
}

///|
pub fn limits() -> Limits {
  {
    blocks: 65536,
    hops: 8192,
    channels: 8192,
    records: 100000000,
    metadata: 16777216,
    output: 67108864,
    samples: 2000000,
  }
}

///|
pub struct Segment {
  offset : Int64
  stored : Int64
  logical : Int64
  size : Int64
  zip : Int32
  columns : Int32
}

///|
pub struct Source {
  name : String
  path : String
  comment : String
  kind : Int32
  bus : Int32
}

///|
pub struct History {
  timestamp : UInt64
  comment : String
}

///|
pub struct Event {
  name : String
  comment : String
  kind : Int32
  sync_base : Int64
  sync_factor : Double
}

///|
pub struct Attachment {
  name : String
  mime : String
  comment : String
  flags : Int32
  md5 : Bytes
  original : Int64
  embedded : Int64
  offset : Int64
}

///|
pub struct Channel {
  address : Int64
  name : String
  unit : String
  comment : String
  source : Source?
  kind : Int32
  sync : Int32
  dtype : Int32
  pos : Int32
  bit : Int32
  width : Int32
  span : Int32
  invalid : Int32?
  all_invalid : Bool
  rule : @cc.Rule
  signal : Array[Segment]
}

///|
pub struct Group {
  address : Int64
  name : String
  source : Source?
  id : UInt64
  cycles : Int32
  bytes : Int32
  stride : Int32
  channels : Array[Channel]
}

///|
pub struct DataGroup {
  address : Int64
  id_size : Int32
  groups : Array[Group]
  chunks : Array[Segment]
}

///|
pub struct Index {
  version : Int32
  timestamp : UInt64
  comment : String
  data : Array[DataGroup]
  history : Array[History]
  events : Array[Event]
  attachments : Array[Attachment]
  limits : Limits
  metadata_bytes : Int32
  file_size : Int64
}

///|
pub fn memory(data : Bytes) -> Reader {
  (offset, size) => {
    guard offset >= 0L &&
      size >= 0 &&
      offset <= (data.length() - size).to_int64() else {
      raise @bin.Fault(offset, "IO", "range outside buffer")
    }
    data[offset.to_int():offset.to_int() + size].to_owned()
  }
}
