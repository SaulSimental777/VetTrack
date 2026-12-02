export type Period = 'semana'|'mes'|'30dias'|'anio'|'personalizado'
export type Comparison = ''|'anterior'|'semana'|'mes'|'anio'|'equivalente'
const iso=(date:Date)=>date.toISOString().slice(0,10)
const parse=(day:string)=>new Date(`${day}T12:00:00Z`)
const shift=(day:string,days:number)=>{const d=parse(day);d.setUTCDate(d.getUTCDate()+days);return iso(d)}
export function reportPeriod(preset:Period,today:string) {
 const d=parse(today)
 if(preset==='semana')return {desde:shift(today,-((d.getUTCDay()+6)%7)),hasta:today}
 if(preset==='30dias')return {desde:shift(today,-29),hasta:today}
 if(preset==='anio')return {desde:today.slice(0,4)+'-01-01',hasta:today}
 return {desde:today.slice(0,7)+'-01',hasta:today}
}
export function comparedPeriod(desde:string,hasta:string,comparison:Comparison,preset?:Period) {
 if(!comparison)return null
 if(comparison==='equivalente')return comparedPeriod(desde,hasta,preset==='semana'?'semana':preset==='anio'?'anio':preset==='mes'?'mes':'anterior')
 if(comparison==='anterior'){const days=Math.round((parse(hasta).getTime()-parse(desde).getTime())/86400000)+1;return {desde:shift(desde,-days),hasta:shift(desde,-1)}}
 if(comparison==='semana')return {desde:shift(desde,-7),hasta:shift(hasta,-7)}
 const move=(value:string)=>{const d=parse(value),day=d.getUTCDate();d.setUTCDate(1);if(comparison==='anio')d.setUTCFullYear(d.getUTCFullYear()-1);else d.setUTCMonth(d.getUTCMonth()-1);const last=new Date(Date.UTC(d.getUTCFullYear(),d.getUTCMonth()+1,0)).getUTCDate();d.setUTCDate(Math.min(day,last));return iso(d)}
 return {desde:move(desde),hasta:move(hasta)}
}
