# Job indexado: Kubernetes crea pods con índices 0..TOTAL-1, como máximo P a la vez.
apiVersion: batch/v1
kind: Job
metadata:
  name: ${RUN_ID}
  labels:
    app: bordes
spec:
  completionMode: Indexed
  completions: ${TOTAL}
  parallelism: ${P}
  backoffLimitPerIndex: 2     # reintenta cada índice hasta 2 veces, sin tumbar el Job completo
  template:
    metadata:
      labels:
        app: bordes
    spec:
      restartPolicy: Never    # requerido por backoffLimitPerIndex
      # Corre como el usuario del equipo: así lo que escribe en /data/salida no queda a nombre de root
      securityContext:
        runAsUser: ${HOST_UID}
        runAsGroup: ${HOST_GID}
        runAsNonRoot: true
      containers:
        - name: worker
          image: bordes:1.0
          imagePullPolicy: IfNotPresent
          env:
            - name: STRATEGY
              value: "${STRATEGY}"
            - name: TOTAL
              value: "${TOTAL}"
            - name: RUN_ID
              value: "${RUN_ID}"
            - name: INPUT_DIR
              value: "${INPUT_DIR}"
            - name: LIMIT
              value: "${LIMIT}"
            - name: SAVE_EDGES
              value: "${SAVE_EDGES}"
            - name: FAIL_INDEX
              value: "${FAIL_INDEX}"
            - name: NODE_NAME
              valueFrom:
                fieldRef:
                  fieldPath: spec.nodeName
          resources:
            requests:
              cpu: "250m"
              memory: "256Mi"
            limits:
              cpu: "1"
              memory: "1Gi"
          volumeMounts:
            - name: datos
              mountPath: /data
      volumes:
        - name: datos
          hostPath:
            path: /data
            type: Directory
