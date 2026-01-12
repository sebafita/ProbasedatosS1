SET SERVEROUTPUT ON;


  --CASO 1


VARIABLE b_run_cliente     VARCHAR2(15);  -- ejemplo: '12345678-9'
VARIABLE b_tramo1_max      NUMBER;        -- ejemplo: 1000000
VARIABLE b_tramo2_max      NUMBER;        -- ejemplo: 3000000
VARIABLE b_peso_base       NUMBER;        -- ejemplo: 1200
VARIABLE b_extra_tramo1    NUMBER;        -- ejemplo: 100
VARIABLE b_extra_tramo2    NUMBER;        -- ejemplo: 300
VARIABLE b_extra_tramo3    NUMBER;        -- ejemplo: 550


EXEC :b_tramo1_max   := 1000000;
EXEC :b_tramo2_max   := 3000000;
EXEC :b_peso_base    := 1200;
EXEC :b_extra_tramo1 := 100;
EXEC :b_extra_tramo2 := 300;
EXEC :b_extra_tramo3 := 550;



DECLARE

  v_inicio_anio_anterior DATE := ADD_MONTHS(TRUNC(SYSDATE, 'YYYY'), -12);
  v_inicio_anio_actual   DATE := TRUNC(SYSDATE, 'YYYY');

  v_nro_cliente       CLIENTE.nro_cliente%TYPE;
  v_nombre_cliente    VARCHAR2(100);
  v_tipo_cliente      VARCHAR2(50);
  v_cod_tipo_cliente  TIPO_CLIENTE.cod_tipo_cliente%TYPE;

  v_monto_total_anual NUMBER := 0;
  v_pesos_total       NUMBER := 0;

  v_extra_por_100k    NUMBER := 0;

  CURSOR c_creditos IS
    SELECT monto_solicitado
    FROM credito_cliente
    WHERE nro_cliente = v_nro_cliente
      AND fecha_otorga_cred >= v_inicio_anio_anterior
      AND fecha_otorga_cred <  v_inicio_anio_actual;

BEGIN

  SELECT c.nro_cliente,
         TRIM(
           c.pnombre || ' ' ||
           NVL(c.snombre || ' ', '') ||
           c.appaterno || ' ' ||
           NVL(c.apmaterno, '')
         ) AS nombre_completo,
         tc.nombre_tipo_cliente,
         tc.cod_tipo_cliente
  INTO   v_nro_cliente, v_nombre_cliente, v_tipo_cliente, v_cod_tipo_cliente
  FROM   cliente c
         JOIN tipo_cliente tc ON tc.cod_tipo_cliente = c.cod_tipo_cliente
  WHERE  (c.numrun || '-' || c.dvrun) = :b_run_cliente;

  
  DELETE FROM cliente_todosuma
  WHERE nro_cliente = v_nro_cliente;

  
  SELECT NVL(SUM(monto_solicitado), 0)
  INTO   v_monto_total_anual
  FROM   credito_cliente
  WHERE  nro_cliente = v_nro_cliente
    AND  fecha_otorga_cred >= v_inicio_anio_anterior
    AND  fecha_otorga_cred <  v_inicio_anio_actual;


  IF v_cod_tipo_cliente = 2 THEN
    IF v_monto_total_anual < :b_tramo1_max THEN
      v_extra_por_100k := :b_extra_tramo1;
    ELSIF v_monto_total_anual <= :b_tramo2_max THEN
      v_extra_por_100k := :b_extra_tramo2;
    ELSE
      v_extra_por_100k := :b_extra_tramo3;
    END IF;
  ELSE
    v_extra_por_100k := 0;
  END IF;

 
  v_pesos_total := 0;

  FOR r IN c_creditos LOOP
    v_pesos_total :=
      v_pesos_total +
      (FLOOR(r.monto_solicitado / 100000) * (:b_peso_base + v_extra_por_100k));
  END LOOP;


  INSERT INTO cliente_todosuma
    (nro_cliente, run_cliente, nombre_cliente, tipo_cliente, monto_solic_creditos, monto_pesos_todosuma)
  VALUES
    (v_nro_cliente, :b_run_cliente, v_nombre_cliente, v_tipo_cliente, v_monto_total_anual, v_pesos_total);

  COMMIT;

  DBMS_OUTPUT.PUT_LINE('CASO 1 OK -> '||v_nombre_cliente||' | RUN: '||:b_run_cliente||
                       ' | Monto: '||v_monto_total_anual||' | Pesos: '||v_pesos_total);

EXCEPTION
  WHEN NO_DATA_FOUND THEN
    DBMS_OUTPUT.PUT_LINE('CASO 1 ERROR: No existe cliente con RUN '||:b_run_cliente);
  WHEN OTHERS THEN
    DBMS_OUTPUT.PUT_LINE('CASO 1 ERROR: '||SQLERRM);
    ROLLBACK;
END;
/





 -- CASO 2



VARIABLE b_nro_cliente      NUMBER;
VARIABLE b_nro_solic_cred   NUMBER;
VARIABLE b_cant_postergar   NUMBER;



DECLARE
  v_inicio_anio_anterior DATE := ADD_MONTHS(TRUNC(SYSDATE, 'YYYY'), -12);
  v_inicio_anio_actual   DATE := TRUNC(SYSDATE, 'YYYY');

  v_cod_credito          CREDITO_CLIENTE.cod_credito%TYPE;

  v_ultima_cuota         CUOTA_CREDITO_CLIENTE.nro_cuota%TYPE;
  v_fecha_ult_venc       CUOTA_CREDITO_CLIENTE.fecha_venc_cuota%TYPE;
  v_valor_ult_cuota      CUOTA_CREDITO_CLIENTE.valor_cuota%TYPE;

  v_tasa_postergacion    NUMBER := 0;
  v_nuevas_cuotas        NUMBER := 0;

  v_cnt_creditos_prev    NUMBER := 0;

  v_i                   NUMBER;
  v_nro_nueva_cuota     NUMBER;
  v_fecha_nuevo_venc    DATE;
  v_valor_nueva_cuota   NUMBER;

BEGIN
 
  SELECT cod_credito
  INTO   v_cod_credito
  FROM   credito_cliente
  WHERE  nro_solic_credito = :b_nro_solic_cred
    AND  nro_cliente       = :b_nro_cliente;

  /* Obtener última cuota del crédito */
  SELECT MAX(nro_cuota)
  INTO   v_ultima_cuota
  FROM   cuota_credito_cliente
  WHERE  nro_solic_credito = :b_nro_solic_cred;

  SELECT fecha_venc_cuota, valor_cuota
  INTO   v_fecha_ult_venc, v_valor_ult_cuota
  FROM   cuota_credito_cliente
  WHERE  nro_solic_credito = :b_nro_solic_cred
    AND  nro_cuota         = v_ultima_cuota;

  /* Reglas de tasa según tipo de crédito */
  v_nuevas_cuotas := :b_cant_postergar;

  IF v_cod_credito = 1 THEN
    -- Hipotecario: 1 sin interés / 2 con 0,5%
    IF v_nuevas_cuotas = 1 THEN
      v_tasa_postergacion := 0;
    ELSIF v_nuevas_cuotas = 2 THEN
      v_tasa_postergacion := 0.005;
    ELSE
      RAISE_APPLICATION_ERROR(-20001, 'Hipotecario permite postergar 1 o 2 cuotas.');
    END IF;

  ELSIF v_cod_credito = 2 THEN
    -- Consumo: 1 con 1%
    IF v_nuevas_cuotas = 1 THEN
      v_tasa_postergacion := 0.01;
    ELSE
      RAISE_APPLICATION_ERROR(-20002, 'Consumo permite postergar solo 1 cuota.');
    END IF;

  ELSIF v_cod_credito = 3 THEN
    -- Automotriz: 1 con 2%
    IF v_nuevas_cuotas = 1 THEN
      v_tasa_postergacion := 0.02;
    ELSE
      RAISE_APPLICATION_ERROR(-20003, 'Automotriz permite postergar solo 1 cuota.');
    END IF;

  ELSE
    RAISE_APPLICATION_ERROR(-20004, 'Tipo de crédito no contemplado.');
  END IF;

  /* Si el cliente tuvo >1 crédito el año anterior, condonar última cuota original */
  SELECT COUNT(*)
  INTO   v_cnt_creditos_prev
  FROM   credito_cliente
  WHERE  nro_cliente = :b_nro_cliente
    AND  fecha_otorga_cred >= v_inicio_anio_anterior
    AND  fecha_otorga_cred <  v_inicio_anio_actual;

  IF v_cnt_creditos_prev > 1 THEN
    UPDATE cuota_credito_cliente
    SET    fecha_pago_cuota = fecha_venc_cuota,
           monto_pagado     = valor_cuota,
           saldo_por_pagar  = 0,
           cod_forma_pago   = NULL
    WHERE  nro_solic_credito = :b_nro_solic_cred
      AND  nro_cuota         = v_ultima_cuota;
  END IF;

  
  FOR v_i IN 1..v_nuevas_cuotas LOOP
    v_nro_nueva_cuota   := v_ultima_cuota + v_i;
    v_fecha_nuevo_venc  := ADD_MONTHS(v_fecha_ult_venc, v_i);
    v_valor_nueva_cuota := ROUND(v_valor_ult_cuota * (1 + v_tasa_postergacion));

    INSERT INTO cuota_credito_cliente
      (nro_solic_credito, nro_cuota, fecha_venc_cuota, valor_cuota,
       fecha_pago_cuota, monto_pagado, saldo_por_pagar, cod_forma_pago)
    VALUES
      (:b_nro_solic_cred, v_nro_nueva_cuota, v_fecha_nuevo_venc, v_valor_nueva_cuota,
       NULL, NULL, NULL, NULL);
  END LOOP;

  COMMIT;

  DBMS_OUTPUT.PUT_LINE('CASO 2 OK -> Cliente '||:b_nro_cliente||
                       ' | Crédito '||:b_nro_solic_cred||
                       ' | Nuevas cuotas: '||v_nuevas_cuotas||
                       ' | Tasa: '||v_tasa_postergacion);

EXCEPTION
  WHEN NO_DATA_FOUND THEN
    DBMS_OUTPUT.PUT_LINE('CASO 2 ERROR: Cliente/Crédito no encontrado.');
  WHEN OTHERS THEN
    DBMS_OUTPUT.PUT_LINE('CASO 2 ERROR: '||SQLERRM);
    ROLLBACK;
END;
/

