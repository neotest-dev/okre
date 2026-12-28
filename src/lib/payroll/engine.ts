export type Shift = "morning" | "night";
export type Status = "pending" | "attended" | "absence" | "paid_leave" | "unpaid_leave" | "rest" | "holiday" | "unscheduled";
export type Rule = {
  id?: string; employee_id:string; effective_from:string; mode:"hourly"|"turn"|"daily"|"monthly";
  hourly_rate:number; morning_rate:number; night_rate:number; daily_rate:number; monthly_salary:number;
  daily_morning:number; monthly_morning:number; ordinary_daily:number|null; ordinary_weekly:number|null;
  ot_first:number; ot_next:number;
};
export type Employee = {id:string;full_name:string;role:string;active:boolean;hired_on:string;ceased_on?:string|null;employment_type:string;dni?:string;notes?:string};
export type Schedule = {id?:string;employee_id:string|null;effective_from:string;effective_to?:string|null;weekday:number|null;work_date:string|null;morning:boolean;night:boolean;paid_rest:boolean;reason:string;morning_in:string;morning_out:string;night_in:string;night_out:string};
export type RecordRow = {id?:string;employee_id:string;work_date:string;shift:Shift;status:Status;clock_in:string|null;clock_out:string|null;pause_minutes:number;note:string;ot_approved:boolean};
export type Input = {employees:Employee[];rules:Rule[];schedules:Schedule[];records:RecordRow[];concepts:{employee_id:string;work_date:string;kind:string;amount:number;note:string}[]};
// Exact rational arithmetic: monetary values are quantized to decimal cents only
// when an amount is determined, never through binary floating-point products.
export class Decimal {
  n:bigint; d:bigint;
  constructor(n:bigint,d=1n){this.n=n;this.d=d;}
  static of(value:number|string){const s=String(value);if(!/^-?\d+(\.\d+)?$/.test(s))throw new Error("Importe decimal inválido");const [a,b=""]=s.split(".");return new Decimal(BigInt(a+b),10n**BigInt(b.length));}
  add(v:Decimal){return new Decimal(this.n*v.d+v.n*this.d,this.d*v.d);}
  mul(v:Decimal){return new Decimal(this.n*v.n,this.d*v.d);}
  div(v:Decimal){if(v.n===0n)throw new Error("División por cero");return new Decimal(this.n*v.d,this.d*v.n);}
  cents(){const sign=this.n<0n?-1n:1n;const n=this.n*sign*100n;return Number(sign*((n*2n+this.d)/(this.d*2n)));}
}
const D=Decimal.of;
export const dates=(from:string,to:string)=>{const out:string[]=[];for(let date=from;date<=to;date=addDays(date,1))out.push(date);return out;};
export function addDays(date:string,n:number){const d=new Date(`${date}T12:00:00Z`);d.setUTCDate(d.getUTCDate()+n);return d.toISOString().slice(0,10);}
export function sunday(date:string){return addDays(date,-new Date(`${date}T12:00:00Z`).getUTCDay());}
export function periodFor(date:string){const d=new Date(`${date}T12:00:00Z`);if(d.getUTCDate()<14)d.setUTCMonth(d.getUTCMonth()-1);d.setUTCDate(14);const from=d.toISOString().slice(0,10);d.setUTCMonth(d.getUTCMonth()+1);d.setUTCDate(13);return {from,to:d.toISOString().slice(0,10)};}
export function minutes(start:string,end:string,pause=0){const parse=(s:string)=>{if(!/^([01]\d|2[0-3]):[0-5]\d$/.test(s))throw new Error("Hora inválida");return Number(s.slice(0,2))*60+Number(s.slice(3));};const a=parse(start),b=parse(end);const elapsed=b>a?b-a:b+1440-a;if(a===b||!Number.isInteger(pause)||pause<0||pause>=elapsed)throw new Error("Entrada, salida o pausa inválidas");return elapsed-pause;}
export function ruleAt(rules:Rule[],id:string,date:string){return rules.filter(r=>r.employee_id===id&&r.effective_from<=date).sort((a,b)=>b.effective_from.localeCompare(a.effective_from))[0];}
export function settlement(total:number,payments:{amount:number;kind:string;reversed_at?:string|null}[]){const valid=payments.filter(p=>!p.reversed_at);const paid=valid.reduce((sum,p)=>sum+D(p.amount).cents(),0);return {paid,advance:valid.filter(p=>p.kind==='advance').reduce((sum,p)=>sum+D(p.amount).cents(),0),pendingPay:Math.max(0,total-paid),payStatus:paid>=total&&total>0?'paid':paid>0?'partial':'pending'};}
export function scheduleAt(schedules:Schedule[],employee:Employee,date:string){
  const weekday=new Date(`${date}T12:00:00Z`).getUTCDay();
  const find=(id:string|null,specific:boolean)=>schedules.filter(s=>s.employee_id===id&&(specific?s.work_date===date:s.work_date===null&&s.weekday===weekday)&&s.effective_from<=date&&(!s.effective_to||s.effective_to>=date)).sort((a,b)=>b.effective_from.localeCompare(a.effective_from))[0];
  const local=find(null,true)??find(null,false);
  const personal=find(employee.id,true)??find(employee.id,false);
  const eligible=date>=employee.hired_on&&(!employee.ceased_on||date<=employee.ceased_on);
  const morning=eligible&&!!local?.morning&&!!personal?.morning;
  const night=eligible&&!!local?.night&&!!personal?.night;
  return {morning,night,paid_rest:!!personal?.paid_rest,local,personal};
}
export function daily(input:Input,employee:Employee,date:string){
  const rule=ruleAt(input.rules,employee.id,date);const schedule=scheduleAt(input.schedules,employee,date);
  const scheduled:Shift[]=(['morning','night'] as Shift[]).filter(s=>schedule[s]);
  const records=input.records.filter(r=>r.employee_id===employee.id&&r.work_date===date);
  const states=scheduled.map(shift=>({shift,row:records.find(r=>r.shift===shift)}));
  const pending=states.filter(s=>!s.row||s.row.status==='pending').length;
  let base=D(0),discount=D(0),workedMinutes=0,workedTurns=0;
  for(const {shift,row} of states){
    if(!rule||!row)continue;
    const worked=row.status==='attended';const paid=worked||row.status==='paid_leave'||row.status==='holiday';
    if(worked)workedTurns++;
    if(rule.mode==='hourly'&&worked){if(!row.clock_in||!row.clock_out)throw new Error("Asistencia horaria incompleta");workedMinutes+=minutes(row.clock_in.slice(0,5),row.clock_out.slice(0,5),row.pause_minutes);}
    if(rule.mode==='hourly'&&!worked&&paid){const times=schedule.personal??schedule.local;if(times)base=base.add(D(rule.hourly_rate).mul(D(minutes((shift==='morning'?times.morning_in:times.night_in).slice(0,5),(shift==='morning'?times.morning_out:times.night_out).slice(0,5)))).div(D(60)));}
    if(rule.mode==='turn'&&paid)base=base.add(D(shift==='morning'?rule.morning_rate:rule.night_rate));
    const weight=scheduled.length===1?D(1):D(shift==='morning'?rule.daily_morning:100-rule.daily_morning).div(D(100));
    if(rule.mode==='daily'&&paid)base=base.add(D(rule.daily_rate).mul(weight));
    if(rule.mode==='monthly'&&(row.status==='absence'||row.status==='unpaid_leave')){
      const share=scheduled.length===1?D(1):D(shift==='morning'?rule.monthly_morning:100-rule.monthly_morning).div(D(100));
      discount=discount.add(D(rule.monthly_salary).div(D(30)).mul(share));
    }
  }
  if(rule?.mode==='hourly')base=base.add(D(rule.hourly_rate).mul(D(workedMinutes)).div(D(60)));
  return {date,rule,schedule,states,pending,workedMinutes,workedTurns,base:base.cents(),discount:discount.cents(),workedDay:workedTurns>0};
}
export function calculate(input:Input,from:string,to:string){
  const rows=input.employees.filter(e=>e.hired_on<=to&&(!e.ceased_on||e.ceased_on>=from)).map(employee=>{
    const days=dates(from,to).map(date=>daily(input,employee,date));let monthly=D(0);let overtime=0,otPending=0,otMinutes=0;
    const weekly=new Map<string,number>();
    // Load preceding days of the first week so weekly thresholds do not reset at payroll boundaries.
    for(const date of dates(sunday(from),addDays(from,-1))){const day=daily(input,employee,date);const ordinary=day.rule?.ordinary_daily;weekly.set(sunday(date),(weekly.get(sunday(date))??0)+(ordinary===null||ordinary===undefined?day.workedMinutes:Math.min(day.workedMinutes,ordinary*60)));}
    for(const day of days){const rule=day.rule;if(!rule)continue;
      if(rule.mode==='monthly'&&day.date>=employee.hired_on&&(!employee.ceased_on||day.date<=employee.ceased_on)){
        const d=new Date(`${day.date}T12:00:00Z`);const count=new Date(Date.UTC(d.getUTCFullYear(),d.getUTCMonth()+1,0)).getUTCDate();monthly=monthly.add(D(rule.monthly_salary).div(D(count)));
      }
      if(rule.mode==='hourly'){
        const key=sunday(day.date),before=weekly.get(key)??0;
        if(rule.ordinary_daily===null||rule.ordinary_weekly===null){if(day.workedMinutes)otPending++;continue;}
        const dailyExtra=Math.max(0,day.workedMinutes-rule.ordinary_daily*60);
        const ordinaryMinutes=day.workedMinutes-dailyExtra;weekly.set(key,before+ordinaryMinutes);
        const weeklyExtra=Math.max(0,before+ordinaryMinutes-rule.ordinary_weekly*60)-Math.max(0,before-rule.ordinary_weekly*60);
        const extra=dailyExtra+weeklyExtra;otMinutes+=extra;
        const premium=D(rule.hourly_rate).mul(D(Math.min(120,extra)).mul(D(rule.ot_first)).add(D(Math.max(0,extra-120)).mul(D(rule.ot_next)))).div(D(6000)).cents();
        if(extra&&day.states.some(s=>s.row?.status==='attended'&&!s.row.ot_approved)){otPending++;}else overtime+=premium;
      }
    }
    const base=monthly.cents()+days.reduce((n,d)=>n+d.base,0);const discounts=days.reduce((n,d)=>n+d.discount,0);
    const concepts=input.concepts.filter(c=>c.employee_id===employee.id&&c.work_date>=from&&c.work_date<=to);
    const additions=concepts.filter(c=>c.kind==='addition').reduce((n,c)=>n+D(c.amount).cents(),0);
    overtime+=concepts.filter(c=>c.kind==='manual_overtime').reduce((n,c)=>n+D(c.amount).cents(),0);
    const otherDiscounts=concepts.filter(c=>c.kind==='deduction').reduce((n,c)=>n+D(c.amount).cents(),0);
    return {employee,days,base,discounts:discounts+otherDiscounts,overtime,otMinutes,otPending,additions,total:Math.max(0,base-discounts-otherDiscounts+overtime+additions),pending:days.reduce((n,d)=>n+d.pending,0),missingRules:days.filter(d=>!d.rule&&(d.schedule.morning||d.schedule.night)).length,workedDays:days.filter(d=>d.workedDay).length,workedTurns:days.reduce((n,d)=>n+d.workedTurns,0),minutes:days.reduce((n,d)=>n+d.workedMinutes,0)};
  });
  return {from,to,rows,totals:{total:rows.reduce((n,r)=>n+r.total,0),discounts:rows.reduce((n,r)=>n+r.discounts,0),overtime:rows.reduce((n,r)=>n+r.overtime,0),pending:rows.reduce((n,r)=>n+r.pending,0),review:rows.reduce((n,r)=>n+r.otPending+r.missingRules,0)}};
}
