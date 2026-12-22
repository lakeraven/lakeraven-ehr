zzset ; synthetic test data for the e-prescribing fixtures (throwaway container only)
 s DUZ=206,DUZ(0)="@",DUZ(2)=7819,DUZ("AG")="I",U="^",DT=$$DT^XLFDT,DTIME=300
 ; logical link, loopback, unused port (file 870)
 n lk,llp s lk=$o(^HLCS(870,"A"),-1)+1,llp=$o(^HLCS(869.1,"B","TCP",0))
 s ^HLCS(870,lk,0)="APSP EPRES^7819^"_llp,^HLCS(870,"B","APSP EPRES",lk)=""
 s ^HLCS(870,lk,400)="127.0.0.1^19999^C^^^^^19999"
 ; prescriber: PROFILE,MD already has the synthetic NPI and DEA; add an SPI
 s ^VA(200,206,"SPI")="1234567893001"
 ; HLO queue counter: a queue never used before fails in INC^HLOSITE on non-Cache M
 s ^HLC("QUEUECOUNT","OUT","APSP EPRES:19999","APSP ERX")=0
 ; clinic and facility phones
 s $p(^SC(3,99),U)="555-555-0101",$p(^AUTTLOC(7819,0),U,11)="555-555-0102"
 ; patients: replace demo address and phone with obviously synthetic values
 n p f p=2,4 s ^DPT(p,.11)="1 SYNTHETIC WAY^^^TESTVILLE^2^00000^^^^^^00000",^DPT(p,.13)="555-555-0100^555-555-0103" k ^DPT(p,.24)
 s $p(^DPT(2,0),U,3)=3180101,$p(^DPT(2,0),U,9)="000000002"
 s ^AUPNPAT(2,41,0)="^9000001.41IP^7819^1",^AUPNPAT(2,41,7819,0)="7819^99902"
 ; pharmacy (file 9009033.9)
 n fda,ien,err
 s fda(9009033.9,"+1,",.01)="SYNTHETIC TEST PHARMACY",fda(9009033.9,"+1,",.02)="9999999",fda(9009033.9,"+1,",.03)="001",fda(9009033.9,"+1,",.04)="1000000004"
 s fda(9009033.9,"+1,",.1)="SYNTHETIC TEST PHARMACY"
 s fda(9009033.9,"+1,",1.1)="2 SYNTHETIC WAY",fda(9009033.9,"+1,",1.3)="TESTVILLE",fda(9009033.9,"+1,",1.4)="AK",fda(9009033.9,"+1,",1.5)="00000"
 s fda(9009033.9,"+1,",2.1)="5555550104",fda(9009033.9,"+1,",2.2)="5555550105",fda(9009033.9,"+1,",6.2)="1"
 d UPDATE^DIE("","fda","ien","err")
 i $d(err) zwr err
 s ^XTMP("ZZEPRX",0)=ien(1)_U_lk
 ; dispense unit NCPDP code ("Tablet", file 9009033.7) for the two drugs
 n q,d s q=0 f  s q=$o(^APSPNCP(9009033.7,q)) q:'q  i $p($g(^(q,0)),U,2)["Tablet",$p(^(0),U,3)="Q" q
 f d=1,2 s ^PSDRUG(d,9999999.145)=q
 ; second drug: a synthetic schedule IV compound, to exercise ZCS and RXC
 s $p(^PSDRUG(2,0),U,3)="4"
 s ^PSDRUG(2,999999935)="1^SYNTHETIC TEST COMPOUND"
 s ^PSDRUG(2,999999936,0)="^50.999999936^1^1",^PSDRUG(2,999999936,1,0)="1^5^"_$o(^PS(50.607,0))_"^1"
 ; vitals for the child (OBX)
 n t,v,n,i s i=9999999-DT
 f v="WT^44","HT^43" s t=$o(^AUTTMSR("B",$p(v,U),0)),n=$o(^AUPNVMSR("A"),-1)+1 s ^AUPNVMSR(n,0)=t_"^2^^"_$p(v,U,2),^AUPNVMSR(n,12)=DT,^AUPNVMSR("AA",2,t,i,n)="",^AUPNVMSR("B",t,n)=""
 ; prescriptions, copied from the demo seed prescription
 d rx(9001,4,1,"I10.") d rx(9002,2,2,"E11.9")
 q
rx(rx,dfn,drug,icd) ;
 m ^PSRX(rx)=^PSRX(1) k ^PSRX(rx,"A"),^PSRX(rx,"ICD"),^PSRX(rx,"INS"),^PSRX(rx,"INS1"),^PSRX(rx,"PI"),^PSRX(rx,3)
 s ^PSRX(rx,0)="X90"_rx_U_dfn_"^1^206^3^"_drug_"^30^30^3^^W^^"_DT_"^^^206^0^1"
 s ^PSRX(rx,2)=DT_".12^"_DT_"^^^"_DT_U_($e(DT,1,3)+1)_$e(DT,4,7)_"^99999-0001-0"_drug_"^^2^^"_DT
 s ^PSRX(rx,"OR1")="1^4^^^206^^^"_DT_".12"
 s ^PSRX(rx,999999921)="^"_icd_"^1^"_+^XTMP("ZZEPRX",0)
 k ^PSRX(rx,"SIG1"),^PSRX(rx,"PRC")
 s ^PSRX(rx,"SIG1",0)="^52.04A^1^1",^PSRX(rx,"SIG1",1,0)="TAKE 1 TABLET BY MOUTH EVERY DAY"
 s ^PSRX(rx,"PRC",0)="^^1^1^"_DT_"^",^PSRX(rx,"PRC",1,0)="SYNTHETIC TEST PRESCRIPTION"
 s $p(^PSRX(rx,6,1,0),U,7)=1
 q
