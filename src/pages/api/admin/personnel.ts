import { getAdmin,isSameOrigin,json,readJson,limaDate } from '../../../lib/admin';
import { calculate,ruleAt,scheduleAt,minutes,periodFor,settlement, type Input } from '../../../lib/payroll/engine';
export const prerender=false;
type Auth=NonNullable<Awaited<ReturnType<typeof getAdmin>>>;
type PersonnelData=Input&{revision:number;runs:any[];payments:any[];legacyTransactions:any[];roles:string[]};
const date=(value:unknown):value is string=>typeof value==='string'&&/^\d{4}-\d{2}-\d{2}$/.test(value)&&!isNaN(Date.parse(value))&&new Date(`${value}T12:00:00Z`).toISOString().slice(0,10)===value;
const uuid=(v:unknown)=>typeof v==='string'&&/^[0-9a-f]{8}-[0-9a-f-]{27,}$/i.test(v);
const number=(v:unknown,min=0,max=1000000)=>typeof v==='number'&&Number.isFinite(v)&&v>=min&&v<=max;
const text=(v:unknown,max=1000)=>typeof v==='string'&&v.length<=max;
async function load(auth:Auth):Promise<PersonnelData>{const [result,rolesResult]=await Promise.all([auth.db.rpc('admin_personnel_data',{p_actor:auth.user.id}),auth.db.from('employee_roles').select('name').eq('active',true).order('name')]);if(result.error)throw new Error('Aplica la migración 202612280006_personnel_payroll.sql para activar Personal y Planillas.');if(rolesResult.error)throw new Error('Aplica la migración 202612290004_employee_roles_settings.sql para cargar los cargos.');return {...result.data,roles:(rolesResult.data??[]).map((role:any)=>role.name)} as PersonnelData;}
function snapshot(data:Awaited<ReturnType<typeof load>>,from:string,to:string){const saved=data.runs.find(r=>r.period_start===from&&r.period_end===to&&r.status==='closed');const result=saved?.snapshot??calculate(data,from,to);return {...result,status:saved?'closed':data.runs.find(r=>r.period_start===from)?.status??'draft',rows:result.rows.map((row:any)=>{const payments=[...data.payments,...(data.legacyTransactions??[])].filter(p=>p.employee_id===row.employee.id&&p.period_start===from&&p.period_end===to);return {...row,...settlement(row.total,payments)};})};}
function range(from:unknown,to:unknown){if(!date(from)||!date(to)||from>to||Date.parse(to)-Date.parse(from)>40*86400000)throw new Error('Periodo inválido (máximo 41 días).');}
export async function GET({request,cookies}:{request:Request;cookies:import('astro').AstroCookies}){
  const auth=await getAdmin(cookies,request);if(!auth)return json({error:'No autorizado.'},401);
  try{const params=new URL(request.url).searchParams;const period=periodFor(limaDate());const from=params.get('from')??period.from,to=params.get('to')??period.to;range(from,to);const data=await load(auth);return json({...data,report:snapshot(data,from,to)});}catch(error){return json({error:(error as Error).message},400);}
}
export async function POST({request,cookies}:{request:Request;cookies:import('astro').AstroCookies}){
  if(!isSameOrigin(request))return json({error:'Solicitud no permitida.'},403);
  const auth=await getAdmin(cookies,request);if(!auth)return json({error:'No autorizado.'},401);
  try{
    const body=await readJson(request);if(!body||typeof body.action!=='string'||!body.data||typeof body.data!=='object'||Array.isArray(body.data))throw new Error('Solicitud inválida.');
    const action=body.action;let payload=body.data as Record<string,any>;
    const data=await load(auth);const employee=data.employees.find(e=>e.id===payload.employee_id);
    if(['rule','record','concept'].includes(action)&&!employee)throw new Error('Selecciona un trabajador.');
    if(action==='employee'){
      if((payload.id&&!uuid(payload.id))||!text(payload.full_name,120)||payload.full_name.trim().length<2||!text(payload.role,80)||!data.roles.includes(payload.role)||!['fixed','occasional'].includes(payload.employment_type)||!date(payload.hired_on)||typeof payload.active!=='boolean'||!text(payload.dni??'',20)||!text(payload.notes??''))throw new Error('Revisa los datos del trabajador y elige un cargo activo en Ajustes.');
      if(payload.ceased_on&&(!date(payload.ceased_on)||payload.ceased_on<payload.hired_on))throw new Error('La fecha de cese debe ser posterior al ingreso.');
    }else if(action==='rule'){
      if(!date(payload.effective_from)||!['hourly','turn','daily','monthly'].includes(payload.mode)||!['hourly_rate','morning_rate','night_rate','daily_rate','monthly_salary'].every(key=>number(payload[key]))||!['daily_morning','monthly_morning'].every(key=>number(payload[key],0,100))||!['ot_first','ot_next'].every(key=>number(payload[key],0,500))||!['ordinary_daily','ordinary_weekly'].every(key=>payload[key]===null||number(payload[key],0.01,key==='ordinary_daily'?24:168)))throw new Error('Revisa tarifas, vigencia y parámetros de sobretiempo.');
    }else if(action==='delete_rule'){
      if(typeof payload.id!=='string'||!data.rules.some(rule=>rule.id===payload.id))throw new Error('Regla salarial inválida.');
    }else if(action==='schedule'){
      if(payload.employee_id!==null&&!data.employees.some(e=>e.id===payload.employee_id))throw new Error('Trabajador inválido.');
      if(!date(payload.effective_from)||(payload.effective_to&&(!date(payload.effective_to)||payload.effective_to<payload.effective_from))||typeof payload.morning!=='boolean'||typeof payload.night!=='boolean'||typeof payload.paid_rest!=='boolean'||!text(payload.reason??'')||!['morning_in','morning_out','night_in','night_out'].every(key=>typeof payload[key]==='string'&&/^([01]\d|2[0-3]):[0-5]\d$/.test(payload[key])))throw new Error('Revisa la programación y las horas.');
      if(payload.work_date){if(!date(payload.work_date)||payload.effective_from!==payload.work_date)throw new Error('La excepción debe tener la misma fecha de vigencia.');payload.weekday=null;}else if(!Number.isInteger(payload.weekday)||payload.weekday<0||payload.weekday>6)throw new Error('Selecciona un día de la semana.');
      if(payload.paid_rest&&(payload.morning||payload.night))throw new Error('El descanso debe dejar ambos turnos sin programar.');
    }else if(action==='record'){
      if(!date(payload.work_date)||!['morning','night'].includes(payload.shift)||!['pending','attended','absence','paid_leave','unpaid_leave','rest','holiday','unscheduled'].includes(payload.status)||!Number.isInteger(payload.pause_minutes)||!number(payload.pause_minutes,0,1439)||typeof payload.ot_approved!=='boolean'||!text(payload.note))throw new Error('Revisa el registro de asistencia.');
      const schedule=scheduleAt(data.schedules,employee!,payload.work_date);if(!schedule[payload.shift as 'morning'|'night'])throw new Error('Turno cerrado o no programado. Agrega primero una excepción en Horarios.');
      const rule=ruleAt(data.rules,employee!.id,payload.work_date);if(!rule)throw new Error('Configura primero la remuneración con su fecha de vigencia.');
      if(rule.mode==='hourly'&&payload.status==='attended'){minutes(payload.clock_in,payload.clock_out,payload.pause_minutes);}else{payload={...payload,clock_in:null,clock_out:null,pause_minutes:0};}
    }else if(action==='concept'){
      if(!date(payload.work_date)||!['addition','deduction','manual_overtime'].includes(payload.kind)||!number(payload.amount,0.01)||!text(payload.note)||payload.note.trim().length<3)throw new Error('Completa fecha, concepto, monto y motivo de autorización.');
    }else if(action==='payment'){
      range(payload.period_start,payload.period_end);if(!data.employees.some(e=>e.id===payload.employee_id)||!uuid(payload.request_id)||!date(payload.occurred_on)||!['advance','partial','settlement'].includes(payload.kind)||!['cash','yape','transfer'].includes(payload.method)||!number(payload.amount,0.01)||!text(payload.operation??'',120)||!text(payload.note??''))throw new Error('Revisa el movimiento de pago.');
    }else if(action==='reverse'){
      if(!uuid(payload.id)||!text(payload.reason)||payload.reason.trim().length<3)throw new Error('Indica el movimiento y el motivo de reversión.');
    }else if(action==='run'){
      range(payload.period_start,payload.period_end);if(!['draft','review','closed'].includes(payload.status))throw new Error('Estado de planilla inválido.');
      const report=calculate(data,payload.period_start,payload.period_end);
      if(payload.status==='closed'&&report.rows.some(r=>r.missingRules))throw new Error('Hay trabajadores programados sin tarifa vigente.');
      if(payload.status==='closed'&&(report.totals.pending||report.totals.review)&&payload.confirm_pending!==true)return json({error:'Hay asistencias u horas extras pendientes. Confirma expresamente para cerrar sin liquidar los conceptos pendientes.',needs_confirmation:true},409);
      payload={period_start:payload.period_start,period_end:payload.period_end,status:payload.status,snapshot:{...report,engine_version:1,monthly_policy:'calendar_day_proration',pending_confirmed:payload.confirm_pending===true,rules:data.rules,schedules:data.schedules,concepts:data.concepts}};
    }else throw new Error('Acción no reconocida.');
    const {data:result,error}=await auth.db.rpc('admin_personnel_write',{p_actor:auth.user.id,p_action:action,p_data:payload,p_revision:data.revision});
    if(error){if(error.message.includes('stale_revision'))throw new Error('Otra persona actualizó los datos. Recarga y vuelve a intentarlo.');if(error.message.includes('closed'))throw new Error('El periodo está cerrado; sus reglas e importes se conservan.');if(error.code==='23505')throw new Error('Ya existe una versión para esa fecha. Usa una vigencia nueva.');throw new Error('No se pudo guardar: revisa vigencias, datos y migración del módulo.');}
    return json({ok:true,result});
  }catch(error){return json({error:(error as Error).message},400);}
}
