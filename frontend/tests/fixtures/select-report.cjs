// Exercise the approved catalog instead of the removed report-type selector.
module.exports=async function selectReport(evaluate,until,catalog,id){
 const entry=catalog.find(r=>r.id===id)
 if(!entry)throw Error('Unknown report '+id)
 await evaluate(`(()=>{const b=[...document.querySelectorAll('.report-category-tabs button')].find(b=>b.textContent===${JSON.stringify(entry.area)});if(!b)throw Error('Missing report category');b.click()})()`)
 await until(()=>evaluate(`[...document.querySelectorAll('.report-options button')].some(b=>b.querySelector('span')?.textContent===${JSON.stringify(entry.title)})`),'catalog report '+id)
 await evaluate(`[...document.querySelectorAll('.report-options button')].find(b=>b.querySelector('span')?.textContent===${JSON.stringify(entry.title)}).click()`)
}
