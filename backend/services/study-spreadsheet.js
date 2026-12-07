const {inflateRawSync}=require('node:zlib')
const excel='application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'
function spreadsheetType(buffer,mime){
 if(mime==='text/csv'){
  const text=new TextDecoder('utf-8',{fatal:true}).decode(buffer)
  if(!text.trim()||/[\x00-\x08\x0b\x0c\x0e-\x1f]/.test(text)||/^\s*</.test(text))throw Error('CSV inválido')
  return mime
 }
 if(mime==='application/vnd.ms-excel'){
  if(buffer.length<512||!buffer.subarray(0,8).equals(Buffer.from('d0cf11e0a1b11ae1','hex'))||buffer.readUInt16LE(28)!==65534||![9,12].includes(buffer.readUInt16LE(30))||!['Workbook','Book'].some(n=>buffer.includes(Buffer.from(n+'\0','utf16le'))))throw Error('XLS inválido')
  return mime
 }
 if(mime!==excel)throw Error('Tipo inválido')
 // Inspect ZIP directory and the two identifying OOXML parts in memory. Never
 // extract user files to disk or execute workbook content; preserve original bytes.
 let end=-1
 for(let i=buffer.length-22;i>=Math.max(0,buffer.length-65557);i--)if(buffer.readUInt32LE(i)===0x06054b50){end=i;break}
 if(end<0||buffer.readUInt16LE(end+4)||buffer.readUInt16LE(end+6))throw Error('ZIP inválido')
 const count=buffer.readUInt16LE(end+10),offset=buffer.readUInt32LE(end+16),entries=new Map();let cursor=offset,total=0
 if(!count||count>2000||offset>=end)throw Error('ZIP inválido')
 for(let i=0;i<count;i++){
  if(cursor+46>end||buffer.readUInt32LE(cursor)!==0x02014b50)throw Error('ZIP inválido')
  const flags=buffer.readUInt16LE(cursor+8),method=buffer.readUInt16LE(cursor+10),size=buffer.readUInt32LE(cursor+20),unpacked=buffer.readUInt32LE(cursor+24),nameSize=buffer.readUInt16LE(cursor+28),extra=buffer.readUInt16LE(cursor+30),comment=buffer.readUInt16LE(cursor+32),local=buffer.readUInt32LE(cursor+42)
  if(cursor+46+nameSize+extra+comment>end)throw Error('ZIP inválido')
  const name=buffer.subarray(cursor+46,cursor+46+nameSize).toString('utf8');total+=unpacked
  if(flags&1||![0,8].includes(method)||entries.has(name)||name.startsWith('/')||name.includes('..')||name.includes('\\')||/vbaProject\.bin$/i.test(name)||total>104857600||local+30>offset||buffer.readUInt32LE(local)!==0x04034b50)throw Error('ZIP inválido')
  const start=local+30+buffer.readUInt16LE(local+26)+buffer.readUInt16LE(local+28)
  if(start+size>offset)throw Error('ZIP inválido')
  entries.set(name,{start,size,unpacked,method});cursor+=46+nameSize+extra+comment
 }
 const read=name=>{const e=entries.get(name);if(!e||e.unpacked>4194304)throw Error('XLSX inválido');const bytes=buffer.subarray(e.start,e.start+e.size),data=e.method===8?inflateRawSync(bytes,{maxOutputLength:4194304}):bytes;if(data.length!==e.unpacked)throw Error('XLSX inválido');return data.toString('utf8')}
 if(!read('[Content_Types].xml').includes('spreadsheetml.sheet.main+xml')||!/<(?:\w+:)?workbook\b/.test(read('xl/workbook.xml')))throw Error('XLSX inválido')
 return excel
}
module.exports={spreadsheetType}
