.timer on
.print 'COPY THROUGH: Oracle -> SQL Server'
DROP TABLE IF EXISTS ms.dbo.ora_orders;
CREATE TABLE ms.dbo.ora_orders AS SELECT * FROM o.T_ORDERS;

DROP TABLE IF EXISTS ms.dbo.ora_types;
CREATE TABLE ms.dbo.ora_types AS SELECT * FROM o.T_TYPES;
