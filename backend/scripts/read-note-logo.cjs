// Authorized, read-only clinic asset inspection. Never prints credentials/paths.
const fs=require('node:fs'),path=require('node:path'),os=require('node:os')
async function main(){
 require('dotenv').config({quiet:true})
 const docs=JSON.parse(fs.readFileSync(process.argv[2],'utf8')),doc=docs.find(d=>d.contenido.logo_archivo)
 if(!doc)throw Error('No stored clinic logo in the supplied snapshots.')
 const {supabaseAdmin}=require('../config/supabase')
 const result=await supabaseAdmin.from('archivo_clinica').select('id_veterinaria,bucket,ruta,categoria,estado,mime').eq('id_archivo',doc.contenido.logo_archivo).single()
 if(result.error||!result.data)throw Error('No se pudo leer la referencia del logo.')
 const file=result.data
 if(file.id_veterinaria!==doc.id_veterinaria||file.categoria!=='logo'||file.estado!=='listo'||!['image/png','image/jpeg'].includes(file.mime))throw Error('Referencia de logo no autorizada para esta clínica.')
 const downloaded=await supabaseAdmin.storage.from(file.bucket).download(file.ruta)
 if(downloaded.error||!downloaded.data)throw Error('No se pudo descargar el logo real.')
 const buffer=Buffer.from(await downloaded.data.arrayBuffer());if(buffer.length>5242880)throw Error('Logo excede el límite permitido.')
 const output=path.join(os.tmpdir(),'vettrack-real-clinic-logo'+(file.mime==='image/png'?'.png':'.jpg'))
 fs.writeFileSync(output,buffer);console.log(JSON.stringify({result:'OK',output,mime:file.mime}))
}
main().catch(error=>{console.error(error.message);process.exitCode=1})
