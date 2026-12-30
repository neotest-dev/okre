import { addDays,daily,periodFor,ruleAt,scheduleAt,type Input } from '../lib/payroll/engine';

const root=document.getElementById('personnel')!;
const $=<T extends HTMLElement>(id:string)=>document.getElementById(id) as T;
const today=()=>new Intl.DateTimeFormat('en-CA',{timeZone:'America/Lima',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
const esc=(s:unknown)=>String(s??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]!));
const money=(c:number)=>`S/ ${(c/100).toFixed(2)}`;
const labels:Record<string,string>={pending:'Pendiente',attended:'Asistió',absence:'Falta',paid_leave:'Permiso remunerado',unpaid_leave:'Permiso no remunerado',rest:'Descanso semanal',holiday:'Feriado',unscheduled:'No programado',morning:'Mañana',night:'Noche',hourly:'Por hora',turn:'Por turno',daily:'Por día',monthly:'Mensual',cash:'Efectivo',yape:'Yape',transfer:'Transferencia',advance:'Adelanto',partial:'Pago parcial',settlement:'Pago de planilla',draft:'Borrador',review:'En revisión',closed:'Cerrada',paid:'Pagado'};
const statuses=['pending','attended','absence'];
let state:Input&{report:any;runs:any[];payments:any[];revision:number;legacyRuns:any[];legacyTransactions:any[];roles:string[]}={employees:[],rules:[],schedules:[],records:[],concepts:[],report:null,runs:[],payments:[],revision:0,legacyRuns:[],legacyTransactions:[],roles:[]};
let busy=false;
const value=(id:string)=>( $(id) as HTMLInputElement).value;
const message=(text:string,bad=false)=>{const el=$('personnel-message');el.textContent=text;el.hidden=!text;el.classList.toggle('error',bad);};
const scheduleTime=(value:unknown,fallback:string)=>String(value??fallback).slice(0,5);
function renderPanel(name:string){if(name==='attendance'){renderAttendance();renderClosure();}else if(name==='employees')renderEmployees();else if(name==='payments')renderPayments();else if(name==='payroll')renderSummary();}
function tab(name:string){root.querySelectorAll<HTMLElement>('[data-panel]').forEach(panel=>panel.hidden=panel.dataset.panel!==name);root.querySelectorAll<HTMLButtonElement>('[data-tab]').forEach(button=>{const selected=button.dataset.tab===name;button.classList.toggle('selected',selected);if(selected)button.setAttribute('aria-current','page');else button.removeAttribute('aria-current');});renderPanel(name);}
function fields(form:HTMLFormElement){return Object.fromEntries(new FormData(form)) as Record<string,any>;}
async function write(action:string,data:Record<string,any>){const response=await fetch('/api/admin/personnel',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({action,data})});const result=await response.json();if(!response.ok)throw new Error(result.error??'No se pudo guardar.');return result;}
async function execute(task:()=>Promise<void>){if(busy)return;busy=true;root.setAttribute('aria-busy','true');try{await task();}catch(error){const reason=(error as Error).message||'Error desconocido al guardar.';message(reason,true);if($('employee-save-status').textContent==='Guardando…')setEmployeeSaveStatus(`No se guardó: ${reason}`,'error');}finally{busy=false;root.removeAttribute('aria-busy');}}
async function load(){message('');const response=await fetch(`/api/admin/personnel?from=${value('period-from')}&to=${value('period-to')}`,{cache:'no-store'});const data=await response.json();if(!response.ok)throw new Error(data.error);state=data;renderSelects();renderRoleOptions();render();message('');}
function renderSelects(){const query=($('payment-search') as HTMLInputElement).value.trim().toLocaleLowerCase('es');root.querySelectorAll<HTMLSelectElement>('.employee-select').forEach(select=>{const old=select.value;const people=state.employees.filter(employee=>!query||employee.full_name.toLocaleLowerCase('es').includes(query)||employee.role.toLocaleLowerCase('es').includes(query));select.innerHTML='<option value="">Selecciona trabajador</option>'+people.map(employee=>`<option value="${esc(employee.id)}">${esc(employee.full_name)} · ${esc(employee.role)}${employee.active?'':' · inactivo'}</option>`).join('');if([...select.options].some(option=>option.value===old))select.value=old;});renderDetailSelect();}
function renderRoleOptions(selected=($('employee-role') as HTMLSelectElement).value){const select=$('employee-role') as HTMLSelectElement;select.innerHTML='<option value="">Selecciona cargo</option>'+state.roles.map(role=>`<option value="${esc(role)}">${esc(role)}</option>`).join('');if(state.roles.includes(selected))select.value=selected;}
function render(){const active=root.querySelector<HTMLButtonElement>('[data-tab].selected')?.dataset.tab??'attendance';renderPanel(active);}

function localScheduleAt(date:string){
  const weekday=new Date(`${date}T12:00:00Z`).getUTCDay();
  return state.schedules.filter(schedule=>schedule.employee_id===null&&schedule.effective_from<=date&&(!schedule.effective_to||schedule.effective_to>=date)&&(schedule.work_date===date||(schedule.work_date===null&&schedule.weekday===weekday))).sort((a,b)=>Number(Boolean(b.work_date))-Number(Boolean(a.work_date))||b.effective_from.localeCompare(a.effective_from))[0];
}

function renderClosure(){
  const form=$('local-closure-form') as HTMLFormElement;const schedule=localScheduleAt(value('attendance-date'));
  (form.elements.namedItem('morning') as HTMLInputElement).checked=Boolean(schedule?.morning);
  (form.elements.namedItem('night') as HTMLInputElement).checked=Boolean(schedule?.night);
  (form.elements.namedItem('reason') as HTMLInputElement).value=schedule?.reason??'';
}

function shiftFields(shift:'morning'|'night',planned:boolean,closed:boolean,hourly:boolean,record:any){
  const existing=record?.status??'pending';
  const options=[...statuses];if(!statuses.includes(existing))options.push(existing);
  const statusOptions=options.map(status=>`<option value="${esc(status)}" ${status===existing?'selected':''}>${esc(labels[status]??'Estado anterior')}</option>`).join('');
  const prefix=shift==='morning'?'Mañana':'Noche';
  return `<div class="attendance-shift ${closed?'closed':''}">
    <label class="shift-title"><input name="${shift}_planned" type="checkbox" ${planned?'checked':''} ${closed?'disabled':''}><b>${prefix}</b>${closed?'<small>Local cerrado</small>':''}</label>
    <div class="shift-fields" ${planned?'':'hidden'}>
      <label>Estado<select name="${shift}_status">${statusOptions}</select></label>
      ${hourly?`<label>Entrada<input name="${shift}_in" type="time" value="${esc(record?.clock_in?.slice(0,5)??'')}"></label><label>Salida<input name="${shift}_out" type="time" value="${esc(record?.clock_out?.slice(0,5)??'')}"></label>`:''}
    </div>
  </div>`;
}

function updateRuleChangeFields(){
  const form=$('employee-form') as HTMLFormElement;
  const change=(form.elements.namedItem('rule_change_type') as HTMLSelectElement).value==='change';
  const label=$('rule-effective-label');label.hidden=!change;
  const date=form.elements.namedItem('rule_effective_from') as HTMLInputElement;
  date.required=change;
  date.min=(form.elements.namedItem('hired_on') as HTMLInputElement).value;
  if(change&&!date.value)date.value=today();
}

function renderAttendance(){
  const date=value('attendance-date');const local=localScheduleAt(date);let total=0,pending=0,planned=0,attended=0,absences=0;
  const dayDate=new Date(`${date}T12:00:00Z`);$('selected-date-label').textContent=new Intl.DateTimeFormat('es-PE',{timeZone:'America/Lima',weekday:'long',day:'numeric',month:'long',year:'numeric'}).format(dayDate);
  const query=($('attendance-search') as HTMLInputElement).value.trim().toLocaleLowerCase('es');
  const visible=state.employees.filter(employee=>(employee.active||state.records.some(record=>record.employee_id===employee.id&&record.work_date===date))&&(!query||employee.full_name.toLocaleLowerCase('es').includes(query)||employee.role.toLocaleLowerCase('es').includes(query)));
  $('attendance-list').innerHTML=visible.map(employee=>{
    const dateBefore=date<employee.hired_on;const dateAfter=Boolean(employee.ceased_on&&date>employee.ceased_on);
    if(dateBefore||dateAfter){return `<article class="attendance-card unavailable"><div><strong>${esc(employee.full_name)}</strong><small>${esc(employee.role)} · ${dateBefore?`Ingresa el ${esc(employee.hired_on)}`:`Cesó el ${esc(employee.ceased_on)}`}</small></div><span>${dateBefore?'Aún no ingresaba':'Fuera de vigencia'}</span></article>`;}
    const day=daily(state,employee,date);const hourly=day.rule?.mode==='hourly';total+=day.base-day.discount;pending+=day.pending;planned+=Number(day.schedule.morning)+Number(day.schedule.night);
    const mRecord=state.records.find(record=>record.employee_id===employee.id&&record.work_date===date&&record.shift==='morning');
    const nRecord=state.records.find(record=>record.employee_id===employee.id&&record.work_date===date&&record.shift==='night');
    for(const record of [mRecord,nRecord])if(record){if(record.status==='attended')attended++;if(record.status==='absence')absences++;}
    const localMorningClosed=Boolean(local&&!local.morning);const localNightClosed=Boolean(local&&!local.night);
    const amountLabel=day.discount?`Descuento − ${money(day.discount)}`:day.rule?.mode==='monthly'?'Sueldo mensual en Resumen':money(day.base);
    return `<article class="attendance-card"><header class="attendance-card-head"><div><strong>${esc(employee.full_name)}</strong><small>${esc(employee.role)} · ${esc(labels[day.rule?.mode??'']??'Falta configurar tarifa')}</small></div><span class="amount">${amountLabel}</span></header>
      <form class="daily-form" data-employee="${esc(employee.id)}" data-hourly="${hourly?'true':'false'}">
        <div class="attendance-shifts">${shiftFields('morning',day.schedule.morning,localMorningClosed,hourly,mRecord)}${shiftFields('night',day.schedule.night,localNightClosed,hourly,nRecord)}</div>
        <label class="attendance-note">Nota (opcional)<input name="note" maxlength="1000" value="${esc(mRecord?.note??nRecord?.note??'')}"></label>
        <button class="attendance-save" ${day.rule?'':'disabled'}>Guardar asistencia</button><span class="save-inline attendance-save-status" role="status" aria-live="polite"></span>
      </form>
    </article>`;
  }).join('')||(query?'<p>No se encontraron trabajadores con ese nombre.</p>':'<p>No hay trabajadores para mostrar en esta fecha.</p>');
  $('day-total').textContent=`Turnos programados ${planned} · Asistieron ${attended} · Faltas ${absences} · Pendientes ${pending} · Total ${money(total)}`;
}

function salaryAmount(rule:any){return Number(rule.mode==='hourly'?rule.hourly_rate:rule.mode==='turn'?rule.morning_rate:rule.mode==='daily'?rule.daily_rate:rule.monthly_salary);}
function renderCompensationHistory(employeeId:string){
  const section=$('compensation-history');section.hidden=!employeeId;
  const list=$('compensation-history-list');
  if(!employeeId){list.innerHTML='';return;}
  const versions=state.rules.filter(rule=>rule.employee_id===employeeId).sort((a,b)=>a.effective_from.localeCompare(b.effective_from));
  list.innerHTML=versions.map((rule,i)=>`<div class="employee-row"><div class="employee-main"><strong>${esc(rule.effective_from)} · ${esc(labels[rule.mode]??rule.mode)}</strong><div class="employee-meta">S/ ${salaryAmount(rule).toFixed(2)}${i===versions.length-1?' · Vigente actualmente':''}</div></div><div class="form-actions"><button type="button" class="secondary edit-salary-rule" data-id="${esc(rule.id)}">Editar</button><button type="button" class="secondary delete-salary-rule" data-id="${esc(rule.id)}" ${versions.length===1?'disabled title="Debe conservarse al menos una regla"':''}>Eliminar</button></div></div>`).join('')||'<p>No hay reglas registradas.</p>';
}
function renderEmployees(){
  const query=($('employee-search') as HTMLInputElement).value.trim().toLocaleLowerCase('es');
  const people=state.employees.filter(employee=>!query||employee.full_name.toLocaleLowerCase('es').includes(query)||employee.role.toLocaleLowerCase('es').includes(query));
  $('employee-list').innerHTML=people.slice().sort((a,b)=>a.full_name.localeCompare(b.full_name,'es')).map(employee=>{
    const rule=ruleAt(state.rules,employee.id,today());const amount=rule?rule.mode==='hourly'?rule.hourly_rate:rule.mode==='turn'?rule.morning_rate:rule.mode==='daily'?rule.daily_rate:rule.monthly_salary:0;
    return `<article class="employee-row"><div class="employee-main"><strong>${esc(employee.full_name)}</strong><div class="employee-meta"><span>${esc(employee.role)}</span><span>Ingreso ${esc(employee.hired_on)}</span><span class="mode-chip">${esc(labels[rule?.mode??'']??'Sin tarifa')}${rule?` · ${money(Math.round(amount*100))}`:''}</span><span class="employee-state ${employee.active?'active':'inactive'}">${employee.active?'Activo':'Inactivo'}</span></div></div><button class="secondary edit-employee" data-id="${esc(employee.id)}">Editar</button></article>`;
  }).join('')||(query?'<p>No se encontraron trabajadores con ese nombre.</p>':'<p>Aún no hay trabajadores registrados.</p>');
}

function renderPayments(){
  const query=($('payment-search') as HTMLInputElement).value.trim().toLocaleLowerCase('es');
  $('payments-list').innerHTML=state.payments.filter(payment=>{const employee=state.employees.find(item=>item.id===payment.employee_id);const text=`${employee?.full_name??''} ${employee?.role??''} ${payment.operation??''} ${payment.note??''}`.toLocaleLowerCase('es');return payment.period_start===value('period-from')&&payment.period_end===value('period-to')&&(!query||text.includes(query));}).map(payment=>{
    const employee=state.employees.find(item=>item.id===payment.employee_id);
    return `<article class="payment-row"><div><strong>${esc(employee?.full_name??'Trabajador')} · ${money(Math.round(Number(payment.amount)*100))}</strong><small>${esc(payment.occurred_on)} · ${esc(labels[payment.kind]??payment.kind)} · ${esc(labels[payment.method]??payment.method)}${payment.operation?` · Operación ${esc(payment.operation)}`:''}${payment.note?` · ${esc(payment.note)}`:''}</small>${payment.reversed_at?`<small>Revertido: ${esc(payment.reversal_reason)}</small>`:''}</div>${payment.reversed_at?'':`<button type="button" class="secondary reverse-payment" data-id="${esc(payment.id)}">Revertir</button>`}</article>`;
  }).join('')||(query?'<p>No hay pagos que coincidan con esa búsqueda en este periodo.</p>':'<p>No hay pagos en este periodo.</p>');
}

function renderSummary(){
  const query=($('summary-search') as HTMLInputElement).value.trim().toLocaleLowerCase('es');const allRows=state.report?.rows??[];const rows=allRows.filter((row:any)=>!query||row.employee.full_name.toLocaleLowerCase('es').includes(query)||row.employee.role.toLocaleLowerCase('es').includes(query));const sum=(key:string)=>rows.reduce((total:number,row:any)=>total+Number(row[key]??0),0);
  const cards:[string,string][]=[['Pago total',money(sum('total'))],['Descuentos',money(sum('discounts'))],['Pagado',money(sum('paid'))],['Saldo',money(sum('pendingPay'))]];
  $('dashboard').innerHTML=cards.map(([label,amount])=>`<article class="summary-card">${label}<strong>${amount}</strong></article>`).join('');
  $('payroll-rows').innerHTML=rows.map((row:any)=>`<tr><td><strong>${esc(row.employee.full_name)}</strong><small>${esc(row.employee.role)}</small></td><td>${esc(labels[ruleAt(state.rules,row.employee.id,value('period-to'))?.mode??'']??'Sin tarifa')}</td><td>${row.minutes?`${(row.minutes/60).toFixed(2)} h`:'—'}</td><td>${row.workedTurns}</td><td>${money(row.monthlyBase??0)}</td><td>${money(row.attendanceBase??row.base)}</td><td>${money(row.discounts)}</td><td><strong>${money(row.total)}</strong></td><td>${money(row.paid)}</td><td>${money(row.pendingPay)}</td></tr>`).join('')||'<tr><td colspan="10">No hay trabajadores en este periodo.</td></tr>';
  $('run-history').innerHTML=state.runs.map(run=>`<article class="employee-row"><span>${esc(run.period_start)} — ${esc(run.period_end)} · ${esc(labels[run.status]??run.status)} · ${money(Math.round(Number(run.snapshot?.totals?.total??0)))}</span><button class="secondary open-run" data-from="${esc(run.period_start)}" data-to="${esc(run.period_end)}">Consultar</button></article>`).join('')||'<p>No hay planillas cerradas.</p>';
}

function renderDetailSelect(){
  const select=$('detail-employee') as HTMLSelectElement;const old=select.value;const query=($('detail-search') as HTMLInputElement).value.trim().toLocaleLowerCase('es');
  const people=state.employees.filter(employee=>!query||employee.full_name.toLocaleLowerCase('es').includes(query)||employee.role.toLocaleLowerCase('es').includes(query));
  select.innerHTML='<option value="">Selecciona trabajador</option>'+people.map(employee=>`<option value="${esc(employee.id)}">${esc(employee.full_name)} · ${esc(employee.role)}</option>`).join('');
  if(query&&people.length===1)select.value=people[0].id;else if([...select.options].some(option=>option.value===old))select.value=old;else select.value='';
}

function detailShiftCell(shift:'morning'|'night',record:Input['records'][number]|undefined,day:ReturnType<typeof daily>){
  const status=record?.status??(day.schedule[shift]?'pending':day.schedule.paid_rest?'rest':day.schedule.local&&!day.schedule.local[shift]?'closed':'unscheduled');
  const label=status==='closed'?'Local cerrado':labels[status]??status;
  const tone=status==='attended'?'attended':status==='absence'||status==='unpaid_leave'?'absence':status==='pending'?'pending':status==='paid_leave'||status==='holiday'?'leave':'neutral';
  const badge=`<span class="detail-status ${tone}">${esc(label)}</span>`;
  const note=record?.note?.trim();
  const showNote=status==='absence'||Boolean(note);
  const detail=showNote?`<details class="shift-note"><summary aria-label="${esc(label)} · ${shift==='morning'?'Mañana':'Noche'} · Ver nota">${badge}<span class="note-hint">Ver nota</span></summary><p>${esc(note||'Sin nota registrada.')}</p></details>`:badge;
  const times=record?.clock_in||record?.clock_out?`<span class="detail-times"><span>Entrada <b>${esc(record.clock_in?.slice(0,5)??'—')}</b></span><span>Salida <b>${esc(record.clock_out?.slice(0,5)??'—')}</b></span>${record.clock_in&&record.clock_out&&record.clock_out.slice(0,5)<record.clock_in.slice(0,5)?'<small>Salida al día siguiente</small>':''}</span>`:'';
  return `<div class="detail-shift">${detail}${times}</div>`;
}

function renderAttendanceDetail(employeeId:string,from:string,to:string){
  if(!from||!to||from>to)throw new Error('Revisa el rango de fechas.');
  if(Date.parse(`${to}T12:00:00Z`)-Date.parse(`${from}T12:00:00Z`)>366*86400000)throw new Error('El rango máximo para esta consulta es un año.');
  const employee=state.employees.find(item=>item.id===employeeId);if(!employee)throw new Error('Selecciona al trabajador.');
  const rows:string[]=[];let totalMinutes=0,totalTurns=0,daysWorked=0,absenceTurns=0,hasHourly=false;
  for(let date=from;date<=to;date=addDays(date,1)){
    const day=daily(state,employee,date);const morning=state.records.find(record=>record.employee_id===employeeId&&record.work_date===date&&record.shift==='morning');const night=state.records.find(record=>record.employee_id===employeeId&&record.work_date===date&&record.shift==='night');
    if(!day.schedule.morning&&!day.schedule.night&&!morning&&!night)continue;
    hasHourly=hasHourly||day.rule?.mode==='hourly';absenceTurns+=[morning,night].filter(record=>record?.status==='absence').length;
    totalMinutes+=day.workedMinutes;totalTurns+=day.workedTurns;if(day.workedTurns)daysWorked++;
    const dateLabel=new Intl.DateTimeFormat('es-PE',{timeZone:'America/Lima',weekday:'short',day:'2-digit',month:'2-digit',year:'numeric'}).format(new Date(`${date}T12:00:00Z`));
    rows.push(`<tr><td><span class="detail-date">${esc(dateLabel)}</span></td><td>${detailShiftCell('morning',morning,day)}</td><td>${detailShiftCell('night',night,day)}</td><td><span class="detail-hours">${day.rule?.mode==='hourly'?(day.workedMinutes/60).toFixed(2)+' h':'—'}</span></td><td><span class="detail-turns ${day.workedTurns?'worked':''}">${day.workedTurns}</span></td></tr>`);
  }
  $('attendance-detail-summary').innerHTML=`<span class="detail-person"><strong>${esc(employee.full_name)}</strong><span>${esc(from)} a ${esc(to)}</span></span><span class="detail-metrics"><span><b>${daysWorked}</b> días asistidos</span><span><b>${totalTurns}</b> turnos asistidos</span><span class="absence-metric"><b>${absenceTurns}</b> faltas por turno</span><span><b>${hasHourly?(totalMinutes/60).toFixed(2)+' h':'—'}</b> ${hasHourly?'registradas':'Horas no aplican'}</span></span>`;
  $('attendance-detail-rows').innerHTML=rows.join('')||'<tr><td colspan="5">No hay turnos programados o registros en este rango.</td></tr>';
}

function fill(form:HTMLFormElement,data:Record<string,any>){for(const [key,item] of Object.entries(data)){const control=form.elements.namedItem(key) as HTMLInputElement|HTMLSelectElement|null;if(control&&'value'in control)control.value=item===null?'':String(item);}}
function updateRateLabel(){const mode=($('employee-form') as HTMLFormElement).elements.namedItem('mode') as HTMLSelectElement;const label:Record<string,string>={hourly:'Tarifa por hora (S/)',turn:'Pago por turno (S/)',daily:'Pago por día (S/)',monthly:'Sueldo mensual (S/)'};$('rate-label').textContent=label[mode.value]??'Tarifa (S/)';}
function setEmployeeSaveStatus(text:string,state:'success'|'saving'|'error'='success'){const status=$('employee-save-status');status.textContent=text;status.className=`save-inline ${state==='success'?'':state}`;}
function setInlineStatus(element:Element|null,text:string,state:'success'|'saving'|'error'='success'){if(!element)return;element.textContent=text;element.className=`save-inline ${state==='success'?'':state}`;}

root.addEventListener('click',event=>{
  const button=(event.target as HTMLElement).closest<HTMLButtonElement>('button');if(!button)return;
  if(button.dataset.tab){tab(button.dataset.tab);return;}
  if(button.classList.contains('edit-employee')){
    const employee=state.employees.find(item=>item.id===button.dataset.id);if(!employee)return;
    const rule=ruleAt(state.rules,employee.id,today());const mode=rule?.mode??'turn';const amount=rule?mode==='hourly'?rule.hourly_rate:mode==='turn'?rule.morning_rate:mode==='daily'?rule.daily_rate:rule.monthly_salary:50;
    const form=$('employee-form') as HTMLFormElement;fill(form,{...employee,ceased_on:employee.ceased_on??'',dni:employee.dni??'',notes:employee.notes??'',mode,amount,rule_change_type:'initial',rule_effective_from:today()});updateRateLabel();updateRuleChangeFields();renderCompensationHistory(employee.id);setEmployeeSaveStatus('');($('save-employee') as HTMLButtonElement).textContent='Guardar cambios';form.scrollIntoView({behavior:'smooth',block:'start'});return;
  }
  if(button.classList.contains('edit-salary-rule')){
    const rule=state.rules.find(item=>item.id===button.dataset.id);if(!rule)return;
    const form=$('employee-form') as HTMLFormElement;
    fill(form,{mode:rule.mode,amount:salaryAmount(rule),rule_change_type:'change',rule_effective_from:rule.effective_from});
    updateRateLabel();updateRuleChangeFields();setEmployeeSaveStatus('Editando versión del '+rule.effective_from+'. Guarda para aplicar la corrección.');
    form.scrollIntoView({behavior:'smooth',block:'start'});return;
  }
  if(button.classList.contains('delete-salary-rule')){
    const rule=state.rules.find(item=>item.id===button.dataset.id);if(!rule)return;
    const employee=state.employees.find(item=>item.id===rule.employee_id);
    if(!confirm(`¿Eliminar la regla de ${employee?.full_name??'este trabajador'} desde ${rule.effective_from}? Los días posteriores usarán la regla anterior hasta el siguiente cambio. No se eliminarán asistencias ni pagos.`))return;
    void execute(async()=>{await write('delete_rule',{id:rule.id});await load();renderCompensationHistory(rule.employee_id);message('Regla salarial eliminada correctamente.');});return;
  }
  if(button.classList.contains('open-run')){($('period-from') as HTMLInputElement).value=button.dataset.from!;($('period-to') as HTMLInputElement).value=button.dataset.to!;void execute(load);return;}
  if(button.classList.contains('reverse-payment')){const reason=prompt('Motivo de reversión del pago:');if(reason)void execute(async()=>{await write('reverse',{id:button.dataset.id,reason});await load();message('Pago revertido correctamente.');});return;}
});

root.addEventListener('change',event=>{
  const target=event.target as HTMLInputElement|HTMLSelectElement;
  if(target.form?.getAttribute('id')==='employee-form')setEmployeeSaveStatus('');
  if(target.form?.classList.contains('daily-form'))setInlineStatus(target.form.querySelector('.attendance-save-status'),'');
  if(target.form?.id==='payment-form')setInlineStatus($('payment-save-status'),'');
  if(target.form?.id==='local-closure-form')setInlineStatus($('closure-save-status'),'');
  if(target.name==='mode'){updateRateLabel();return;}
  if(target.name==='rule_change_type'||target.name==='hired_on'){updateRuleChangeFields();return;}
  if(target.name==='morning_planned'||target.name==='night_planned'){const panel=target.closest('.attendance-shift')?.querySelector<HTMLElement>('.shift-fields');if(panel)panel.hidden=!(target as HTMLInputElement).checked;return;}
  if(target.id==='attendance-date'){renderAttendance();renderClosure();}
});

$('attendance-search').addEventListener('input',renderAttendance);
$('employee-search').addEventListener('input',renderEmployees);
$('payment-search').addEventListener('input',()=>{renderSelects();renderPayments();});
$('summary-search').addEventListener('input',renderSummary);
$('detail-search').addEventListener('input',renderDetailSelect);
($('employee-form') as HTMLFormElement).addEventListener('input',()=>setEmployeeSaveStatus(''));
($('payment-form') as HTMLFormElement).addEventListener('input',()=>setInlineStatus($('payment-save-status'),''));
($('local-closure-form') as HTMLFormElement).addEventListener('input',()=>setInlineStatus($('closure-save-status'),''));
const manualDialog=$('manual-dialog') as HTMLDialogElement;
($('manual-open') as HTMLButtonElement).addEventListener('click',()=>manualDialog.showModal());
for(const id of ['manual-close','manual-done'])$(id).addEventListener('click',()=>manualDialog.close());
manualDialog.addEventListener('click',event=>{if(event.target===manualDialog)manualDialog.close();});

root.addEventListener('submit',event=>{
  event.preventDefault();const form=event.target as HTMLFormElement;const data=fields(form);
  // The employee's input[name="id"] shadows form.id in browsers.
  const formId=form.getAttribute('id');
  if(busy){if(formId==='employee-form')setEmployeeSaveStatus('Hay una operación en curso. Espera y vuelve a guardar.','error');return;}
  void execute(async()=>{
    if(formId==='attendance-detail-form'){
      renderAttendanceDetail(String(data.employee_id??''),String(data.from??''),String(data.to??''));return;
    }
    if(formId==='local-closure-form'){
      const date=value('attendance-date');const current=localScheduleAt(date);const morning=(form.elements.namedItem('morning') as HTMLInputElement).checked;const night=(form.elements.namedItem('night') as HTMLInputElement).checked;
      await write('schedule',{employee_id:null,effective_from:date,effective_to:date,weekday:null,work_date:date,morning,night,paid_rest:false,reason:String(data.reason??'').trim()||'Cierre del local',morning_in:scheduleTime(current?.morning_in,'08:00'),morning_out:scheduleTime(current?.morning_out,'16:00'),night_in:scheduleTime(current?.night_in,'18:00'),night_out:scheduleTime(current?.night_out,'00:00')});await load();setInlineStatus($('closure-save-status'),'Guardado correctamente');return;
    }
    if(form.classList.contains('daily-form')){
      const employee=state.employees.find(item=>item.id===form.dataset.employee);if(!employee)throw new Error('Trabajador no encontrado.');
      const date=value('attendance-date');if(date<employee.hired_on||(employee.ceased_on&&date>employee.ceased_on))throw new Error('La fecha debe estar dentro de la vigencia del trabajador.');
      const morning=(form.elements.namedItem('morning_planned') as HTMLInputElement).checked;const night=(form.elements.namedItem('night_planned') as HTMLInputElement).checked;const local=localScheduleAt(date);
      if((morning&&local&&!local.morning)||(night&&local&&!local.night))throw new Error('El local está cerrado en ese turno.');
      const current=scheduleAt(state.schedules,employee,date);
      if(morning!==current.morning||night!==current.night){await write('schedule',{employee_id:employee.id,effective_from:date,effective_to:date,weekday:null,work_date:date,morning,night,paid_rest:false,reason:'Programación diaria tipo planilla',morning_in:scheduleTime(current.personal?.morning_in??local?.morning_in,'08:00'),morning_out:scheduleTime(current.personal?.morning_out??local?.morning_out,'16:00'),night_in:scheduleTime(current.personal?.night_in??local?.night_in,'18:00'),night_out:scheduleTime(current.personal?.night_out??local?.night_out,'00:00')});}
      const hourly=form.dataset.hourly==='true';const note=String(data.note??'').trim();
      for(const shift of ['morning','night'] as const){const planned=shift==='morning'?morning:night;if(!planned)continue;const status=String(data[`${shift}_status`]??'pending');const clockIn=hourly&&status==='attended'?String(data[`${shift}_in`]??'')||null:null;const clockOut=hourly&&status==='attended'?String(data[`${shift}_out`]??'')||null:null;await write('record',{employee_id:employee.id,work_date:date,shift,status,clock_in:clockIn,clock_out:clockOut,pause_minutes:0,note,ot_approved:false});}
      await load();const savedForm=[...root.querySelectorAll<HTMLFormElement>('.daily-form')].find(item=>item.dataset.employee===employee.id);setInlineStatus(savedForm?.querySelector('.attendance-save-status')??null,'Guardado correctamente');return;
    }
    if(formId==='employee-form'){
      setEmployeeSaveStatus('Guardando…','saving');
      const id=String(data.id??'');const current=id?state.employees.find(employee=>employee.id===id):undefined;const rate=Number(data.amount);if(!Number.isFinite(rate)||rate<0){setEmployeeSaveStatus('Revisa la tarifa.','error');throw new Error('Revisa la tarifa.');}
      const effectiveFrom=String(data.rule_change_type)==='change'?String(data.rule_effective_from):String(data.hired_on);
      if(!effectiveFrom||effectiveFrom<String(data.hired_on))throw new Error('La fecha de cambio debe ser igual o posterior al ingreso.');
      const employeeResult=await write('employee',{id:id||undefined,full_name:String(data.full_name).trim(),role:String(data.role).trim(),employment_type:current?.employment_type??'fixed',hired_on:data.hired_on,ceased_on:current?.ceased_on??null,active:data.active==='true',dni:current?.dni??'',notes:current?.notes??''});const employeeId=id||employeeResult.result.id;const mode=String(data.mode);
      await write('rule',{employee_id:employeeId,effective_from:effectiveFrom,mode,hourly_rate:mode==='hourly'?rate:6.25,morning_rate:mode==='turn'?rate:50,night_rate:mode==='turn'?rate:50,daily_rate:mode==='daily'?rate:80,monthly_salary:mode==='monthly'?rate:0,daily_morning:57.5,monthly_morning:57,ordinary_daily:null,ordinary_weekly:null,ot_first:0,ot_next:0});
      form.reset();fill(form,{id:'',employment_type:'fixed',ceased_on:'',dni:'',notes:'',active:'true',hired_on:today(),role:state.roles[0]??'',mode:'turn',amount:50,rule_change_type:'initial',rule_effective_from:today()});updateRateLabel();updateRuleChangeFields();($('save-employee') as HTMLButtonElement).textContent='Guardar trabajador';renderCompensationHistory('');await load();setEmployeeSaveStatus('Guardado correctamente');return;
    }
    if(formId==='payment-form'){
      if(!data.employee_id)throw new Error('Elige al trabajador.');
      await write('payment',{...data,request_id:crypto.randomUUID(),period_start:value('period-from'),period_end:value('period-to'),amount:Number(data.amount),note:String(data.note??'').trim(),operation:String(data.operation??'').trim()});form.reset();fill(form,{occurred_on:today()});await load();setInlineStatus($('payment-save-status'),'Pago guardado correctamente');return;
    }
  });
});

for(const id of ['period-from','period-to'])$(id).addEventListener('change',()=>void execute(load));
$('reload').addEventListener('click',()=>void execute(load));
for(const [id,amount] of [['previous-day',-1],['next-day',1]] as const)$(id).addEventListener('click',()=>{($('attendance-date') as HTMLInputElement).value=addDays(value('attendance-date'),amount);renderAttendance();renderClosure();});
$('new-employee').addEventListener('click',()=>{const form=$('employee-form') as HTMLFormElement;form.reset();fill(form,{id:'',employment_type:'fixed',ceased_on:'',dni:'',notes:'',active:'true',hired_on:today(),role:state.roles[0]??'',mode:'turn',amount:50,rule_change_type:'initial',rule_effective_from:today()});updateRateLabel();updateRuleChangeFields();setEmployeeSaveStatus('');($('save-employee') as HTMLButtonElement).textContent='Guardar trabajador';renderCompensationHistory('');});
$('export').addEventListener('click',()=>void execute(async()=>{const ExcelJS=(await import('exceljs')).default;const book=new ExcelJS.Workbook();const sheet=book.addWorksheet('Resumen');sheet.addRow(['Trabajador','Cargo','Modalidad','Horas','Turnos','Mensual S/','Asistencia S/','Descuento S/','Total S/','Pagado S/','Saldo S/']);for(const row of state.report?.rows??[]){const monthly=Number(row.monthlyBase??0),attendance=Number(row.attendanceBase??(Number(row.base??0)-monthly));sheet.addRow([row.employee.full_name,row.employee.role,labels[ruleAt(state.rules,row.employee.id,value('period-to'))?.mode??'']??'Sin tarifa',Number(row.minutes??0)/60,row.workedTurns,monthly/100,attendance/100,row.discounts/100,row.total/100,row.paid/100,row.pendingPay/100]);}sheet.getRow(1).font={bold:true};sheet.columns.forEach(column=>column.width=18);const buffer=await book.xlsx.writeBuffer();const link=document.createElement('a');link.href=URL.createObjectURL(new Blob([buffer]));link.download=`OKRE-planilla-${value('period-from')}-${value('period-to')}.xlsx`;link.click();URL.revokeObjectURL(link.href);message('Excel descargado.');}));

const period=periodFor(today());fill($('employee-form') as HTMLFormElement,{id:'',employment_type:'fixed',ceased_on:'',dni:'',notes:'',active:'true',hired_on:today(),mode:'turn',amount:50});($('period-from') as HTMLInputElement).value=period.from;($('period-to') as HTMLInputElement).value=period.to;($('attendance-date') as HTMLInputElement).value=today();fill($('payment-form') as HTMLFormElement,{occurred_on:today()});fill($('attendance-detail-form') as HTMLFormElement,{from:period.from,to:period.to});updateRateLabel();void execute(load);
