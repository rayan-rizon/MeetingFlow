import React from 'react';
import {Html, Head, Body, Container, Section, Row, Column, Img, Heading, Text, Preview, Button, Link} from 'react-email';
import {colors as c, font} from './tokens.mjs';
const h=React.createElement;
const assets='https://rapewbvtyyscdjrmpqxc.supabase.co/storage/v1/object/public/email-assets';
/** Shared React Email component. Dynamic data enters as props; the Edge build uses safe slots. */
export function TransactionalEmail(p) {
 return h(Html,{lang:'en',dir:'ltr'},
  h(Head,null,h('meta',{name:'color-scheme',content:'dark'}),h('meta',{name:'supported-color-schemes',content:'dark'}),
   h('style',null,'a:focus-visible{outline:2px solid #df783d;outline-offset:4px} body,table,td,a{-webkit-text-size-adjust:100%;-ms-text-size-adjust:100%}')),
  h(Body,{style:{margin:0,padding:'32px 12px',backgroundColor:c.canvas,fontFamily:font,color:c.text}},
   h(Preview,{style:{display:'none',overflow:'hidden',lineHeight:'1px',opacity:0,maxHeight:0,maxWidth:0,msoHide:'all'}},p.preheader),
   h('div',{lang:'en',dir:'ltr'},
    h(Container,{style:{width:'100%',maxWidth:'560px',backgroundColor:c.surface,borderRadius:'12px',overflow:'hidden'}},
     h(Section,{style:{padding:'28px 28px 24px',borderBottom:`1px solid ${c.rule}`,textAlign:'center'}},
      h('table',{role:'presentation',align:'center',cellPadding:0,cellSpacing:0,border:0,style:{margin:'0 auto'}},
       h('tbody',null,h('tr',null,
        h('td',{style:{paddingRight:'10px',verticalAlign:'middle'}},h(Img,{src:assets+'/brand.png',width:28,height:28,alt:'',style:{display:'block'}})),
        h('td',{style:{color:c.text,fontSize:'17px',fontWeight:600,letterSpacing:'-0.3px',verticalAlign:'middle'}},'Meeting Flow'))))),
     h(Section,{style:{padding:'32px 28px 28px'}},
      h(Row,{style:{marginBottom:'16px'}},h(Column,{width:27},h(Img,{src:assets+'/'+p.icon+'.png',width:18,height:18,alt:''})),
       h(Column,{style:{color:c.muted,fontSize:'12px',fontWeight:500,letterSpacing:'0.2px'}},p.category)),
      h(Heading,{as:'h1',style:{margin:'0 0 16px',fontSize:'30px',lineHeight:'36px',fontWeight:500,letterSpacing:'-0.7px',color:c.text}},p.heading),
      h(Text,{style:{margin:'0',fontSize:'16px',lineHeight:'26px',color:c.secondary}},p.body),
      h('div',null,p.code),h('div',null,p.details),
      h('div',null,'MF_ACTION_START'),
      h(Section,{style:{marginTop:'28px',marginBottom:'24px',textAlign:'center'}},
       h(Button,{href:p.actionUrl,style:{boxSizing:'border-box',backgroundColor:c.action,color:c.actionText,borderRadius:'7px',padding:'15px 28px',fontSize:'15px',fontWeight:600,lineHeight:'20px',textDecoration:'none',textAlign:'center'}},p.actionLabel)),
      h('div',null,'MF_ACTION_END'),
      h('div',null,p.note),
      h(Text,{style:{margin:'28px 0 0',textAlign:'center',fontSize:'13px',lineHeight:'21px',color:c.muted}},'Need a hand? ',
       h(Link,{href:'mailto:support@meetingflowapp.com',style:{color:c.secondary,textDecoration:'underline'}},'Contact support')))),
    h(Section,{style:{maxWidth:'560px',margin:'0 auto',padding:'20px 16px 0',textAlign:'center'}},
     h(Text,{style:{margin:0,fontSize:'12px',lineHeight:'20px',color:c.muted}},'An account update from Meeting Flow.'),
     h(Text,{style:{margin:'4px 0 0',fontSize:'12px',lineHeight:'20px',color:c.muted}},
      h(Link,{href:'https://www.meetingflowapp.com',style:{color:c.muted,textDecoration:'none'}},'meetingflowapp.com'),' · ',
      h(Link,{href:'https://www.meetingflowapp.com/privacy',style:{color:c.muted,textDecoration:'none'}},'Privacy'))))));
}
TransactionalEmail.PreviewProps={preheader:'Your Pro plan renewed successfully.',heading:'Your plan is renewed.',category:'Subscription update',body:'You’re all set. Your Pro plan has renewed successfully and your access continues without interruption.',icon:'check-neutral-v2',actionUrl:'https://www.meetingflowapp.com/dashboard/billing',actionLabel:'View billing',details:'',code:'',note:''};
