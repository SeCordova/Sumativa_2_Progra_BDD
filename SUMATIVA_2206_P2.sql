VARIABLE B_ANNO NUMBER;
BEGIN
  :B_ANNO := EXTRACT(YEAR FROM SYSDATE) - 1;
END;
/
PRINT B_ANNO;

SET SERVEROUTPUT ON;
SET DEFINE OFF;

DECLARE

  TYPE t_varray_tipos IS VARRAY(2) OF VARCHAR2(50);
  v_tipos t_varray_tipos := t_varray_tipos('Avance en Efectivo','Sper Avance en Efectivo');

  v_anno NUMBER := :B_ANNO;

  e_fk_violation EXCEPTION;                       
  PRAGMA EXCEPTION_INIT(e_fk_violation, -2291);    

  e_tramo_inexistente EXCEPTION;                  

  TYPE r_detalle IS RECORD(
    numrun            cliente.numrun%TYPE,
    dvrun             cliente.dvrun%TYPE,
    nro_tarjeta       tarjeta_cliente.nro_tarjeta%TYPE,
    nro_transaccion   transaccion_tarjeta_cliente.nro_transaccion%TYPE,
    fecha_transaccion transaccion_tarjeta_cliente.fecha_transaccion%TYPE,
    tipo_transaccion  tipo_transaccion_tarjeta.nombre_tptran_tarjeta%TYPE,
    monto_total       transaccion_tarjeta_cliente.monto_total_transaccion%TYPE
  );

  v_row r_detalle;

  CURSOR c_resumen IS
    SELECT TO_CHAR(t.fecha_transaccion,'MMYYYY') AS mes_anno,
           tt.nombre_tptran_tarjeta              AS tipo_transaccion
      FROM transaccion_tarjeta_cliente t
      JOIN tipo_transaccion_tarjeta tt
        ON tt.cod_tptran_tarjeta = t.cod_tptran_tarjeta
     WHERE EXTRACT(YEAR FROM t.fecha_transaccion) = v_anno
       AND tt.nombre_tptran_tarjeta IN (v_tipos(1), v_tipos(2))
     GROUP BY TO_CHAR(t.fecha_transaccion,'MMYYYY'),
              tt.nombre_tptran_tarjeta
     ORDER BY TO_CHAR(t.fecha_transaccion,'MMYYYY') ASC,
              tt.nombre_tptran_tarjeta ASC;

  CURSOR c_detalle(p_mes_anno VARCHAR2, p_tipo VARCHAR2) IS
    SELECT c.numrun,
           c.dvrun,
           tc.nro_tarjeta,
           t.nro_transaccion,
           t.fecha_transaccion,
           tt.nombre_tptran_tarjeta AS tipo_transaccion,
           t.monto_total_transaccion AS monto_total
      FROM transaccion_tarjeta_cliente t
      JOIN tipo_transaccion_tarjeta tt
        ON tt.cod_tptran_tarjeta = t.cod_tptran_tarjeta
      JOIN tarjeta_cliente tc
        ON tc.nro_tarjeta = t.nro_tarjeta
      JOIN cliente c
        ON c.numrun = tc.numrun
     WHERE EXTRACT(YEAR FROM t.fecha_transaccion) = v_anno
       AND tt.nombre_tptran_tarjeta = p_tipo
       AND TO_CHAR(t.fecha_transaccion,'MMYYYY') = p_mes_anno
     ORDER BY t.fecha_transaccion ASC, c.numrun ASC;

  v_porc_aporte   tramo_aporte_sbif.porc_aporte_sbif%TYPE;
  v_aporte        NUMBER(10);
  v_total_monto   NUMBER(10);
  v_total_aporte  NUMBER(10);

  v_total_registros NUMBER := 0;
  v_procesados      NUMBER := 0;

BEGIN

  EXECUTE IMMEDIATE 'TRUNCATE TABLE DETALLE_APORTE_SBIF';
  EXECUTE IMMEDIATE 'TRUNCATE TABLE RESUMEN_APORTE_SBIF';

  SELECT COUNT(*)
    INTO v_total_registros
    FROM transaccion_tarjeta_cliente t
    JOIN tipo_transaccion_tarjeta tt
      ON tt.cod_tptran_tarjeta = t.cod_tptran_tarjeta
   WHERE EXTRACT(YEAR FROM t.fecha_transaccion) = v_anno
     AND tt.nombre_tptran_tarjeta IN (v_tipos(1), v_tipos(2));

  FOR r IN c_resumen LOOP
    v_total_monto  := 0;
    v_total_aporte := 0;

    OPEN c_detalle(r.mes_anno, r.tipo_transaccion);
    LOOP
      FETCH c_detalle INTO v_row;
      EXIT WHEN c_detalle%NOTFOUND;

      BEGIN
        SELECT porc_aporte_sbif
          INTO v_porc_aporte
          FROM tramo_aporte_sbif
         WHERE v_row.monto_total BETWEEN tramo_inf_av_sav AND tramo_sup_av_sav;
      EXCEPTION
        WHEN NO_DATA_FOUND THEN
          RAISE e_tramo_inexistente;
      END;

      v_aporte := ROUND(v_row.monto_total * (v_porc_aporte/100));

      INSERT INTO detalle_aporte_sbif
        (numrun, dvrun, nro_tarjeta, nro_transaccion, fecha_transaccion,
         tipo_transaccion, monto_transaccion, aporte_sbif)
      VALUES
        (v_row.numrun, v_row.dvrun, v_row.nro_tarjeta, v_row.nro_transaccion, v_row.fecha_transaccion,
         v_row.tipo_transaccion, v_row.monto_total, v_aporte);

      v_total_monto  := v_total_monto  + v_row.monto_total;
      v_total_aporte := v_total_aporte + v_aporte;
      v_procesados   := v_procesados   + 1;
    END LOOP;
    CLOSE c_detalle;

    INSERT INTO resumen_aporte_sbif
      (mes_anno, tipo_transaccion, monto_total_transacciones, aporte_total_abif)
    VALUES
      (r.mes_anno, r.tipo_transaccion, v_total_monto, v_total_aporte);

  END LOOP;

  IF v_procesados = v_total_registros THEN
    COMMIT;
    DBMS_OUTPUT.PUT_LINE('OK: Procesados '||v_procesados||' de '||v_total_registros||' registros. COMMIT realizado.');
  ELSE
    ROLLBACK;
    RAISE_APPLICATION_ERROR(-20010,
      'ERROR: No se procesaron todos los registros. Procesados='||v_procesados||' Total='||v_total_registros||'. Se ejecto ROLLBACK.');
  END IF;

EXCEPTION
  WHEN e_tramo_inexistente THEN
    ROLLBACK;
    DBMS_OUTPUT.PUT_LINE('ERROR (e_tramo_inexistente): No existe tramo en TRAMO_APORTE_SBIF para algun MONTO_TOTAL_TRANSACCION.');
    RAISE;
  WHEN e_fk_violation THEN
    ROLLBACK;
    DBMS_OUTPUT.PUT_LINE('ERROR (e_fk_violation ORA-02291): Problema de clave foranea al insertar resultados.');
    RAISE;
  WHEN OTHERS THEN
    ROLLBACK;
    DBMS_OUTPUT.PUT_LINE('ERROR (OTHERS): '||SQLERRM);
    RAISE;
END;
/

SELECT * FROM detalle_aporte_sbif ORDER BY fecha_transaccion, numrun;
SELECT * FROM resumen_aporte_sbif ORDER BY mes_anno, tipo_transaccion;
